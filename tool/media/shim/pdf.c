/* PDF operations over PDFium's public C API: info, extract_text, render,
 * merge, split, fill_form and create. No encryption, signing or JavaScript. */
#include "shim.h"

#include <fpdf_annot.h>
#include <fpdf_doc.h>
#include <fpdf_edit.h>
#include <fpdf_flatten.h>
#include <fpdf_formfill.h>
#include <fpdf_ppo.h>
#include <fpdf_save.h>
#include <fpdf_text.h>
#include <fpdfview.h>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

static int g_pdf_ready = 0;

static void pdf_init(void) {
  if (g_pdf_ready) return;
  FPDF_LIBRARY_CONFIG cfg;
  memset(&cfg, 0, sizeof(cfg));
  cfg.version = 2;
  FPDF_InitLibraryWithConfig(&cfg);
  g_pdf_ready = 1;
}

/* ---- form fill environment ---- */

static void form_invalidate(FPDF_FORMFILLINFO *self, FPDF_PAGE page,
                            double left, double top, double right,
                            double bottom) {
  (void)self;
  (void)page;
  (void)left;
  (void)top;
  (void)right;
  (void)bottom;
}

static FPDF_FORMFILLINFO *form_info(void) {
  static FPDF_FORMFILLINFO info;
  static int init = 0;
  if (!init) {
    memset(&info, 0, sizeof(info));
    info.version = 1;
    info.FFI_Invalidate = form_invalidate;
    init = 1;
  }
  return &info;
}

/* ---- document lifetime ---- */

typedef struct {
  FPDF_DOCUMENT doc;
  uint8_t *buf;
  size_t size;
} PdfDoc;

static int pdf_open(const char *path, PdfDoc *out, char **err) {
  out->doc = NULL;
  out->buf = NULL;
  out->size = 0;
  if (em_read_file(path, &out->buf, &out->size, err) != 0) return -1;
  if (out->size == 0) {
    free(out->buf);
    out->buf = NULL;
    em_set_err(err, "%s is empty.", path);
    return -1;
  }
  out->doc = FPDF_LoadMemDocument64(out->buf, out->size, NULL);
  if (!out->doc) {
    unsigned long e = FPDF_GetLastError();
    free(out->buf);
    out->buf = NULL;
    if (e == FPDF_ERR_PASSWORD) {
      em_set_err(err, "%s is password-protected; encrypted PDFs are not "
                      "supported.", path);
    } else if (e == FPDF_ERR_SECURITY) {
      em_set_err(err, "%s uses a security scheme this build cannot read.",
                 path);
    } else if (e == FPDF_ERR_FORMAT) {
      em_set_err(err, "%s is not a PDF.", path);
    } else {
      em_set_err(err, "Cannot open %s as a PDF (error %lu).", path, e);
    }
    return -1;
  }
  return 0;
}

static void pdf_close(PdfDoc *d) {
  if (d->doc) FPDF_CloseDocument(d->doc);
  free(d->buf);
  d->doc = NULL;
  d->buf = NULL;
}

/* ---- pages ---- */

static int append_page(int **list, int *len, int *cap, int page, char **err) {
  if (*len == *cap) {
    int ncap = *cap ? *cap * 2 : 16;
    int *p = (int *)realloc(*list, (size_t)ncap * sizeof(int));
    if (!p) {
      em_set_err(err, "Out of memory.");
      return -1;
    }
    *list = p;
    *cap = ncap;
  }
  (*list)[(*len)++] = page;
  return 0;
}

/* "1-3,5" to zero-based indices; null or empty means every page. */
static int parse_pages(const char *spec, int count, int **out, int *n,
                       char **err) {
  *out = NULL;
  *n = 0;
  if (count <= 0) {
    em_set_err(err, "The document has no pages.");
    return -1;
  }
  int *list = NULL;
  int len = 0, cap = 0;
  if (!spec || !spec[0]) {
    for (int i = 0; i < count; i++) {
      if (append_page(&list, &len, &cap, i, err) != 0) {
        free(list);
        return -1;
      }
    }
    *out = list;
    *n = len;
    return 0;
  }
  const char *p = spec;
  while (*p) {
    while (*p == ' ' || *p == '\t' || *p == ',') p++;
    if (!*p) break;
    char *end = NULL;
    long a = strtol(p, &end, 10);
    if (end == p) {
      em_set_err(err, "Invalid page selection: %s", spec);
      free(list);
      return -1;
    }
    long b = a;
    p = end;
    while (*p == ' ' || *p == '\t') p++;
    if (*p == '-') {
      p++;
      while (*p == ' ' || *p == '\t') p++;
      b = strtol(p, &end, 10);
      if (end == p) {
        em_set_err(err, "Invalid page range: %s", spec);
        free(list);
        return -1;
      }
      p = end;
    }
    if (a < 1 || b < a || b > count) {
      em_set_err(err, "Pages %ld-%ld are outside the document's 1-%d.", a, b,
                 count);
      free(list);
      return -1;
    }
    for (long page = a; page <= b; page++) {
      if (append_page(&list, &len, &cap, (int)(page - 1), err) != 0) {
        free(list);
        return -1;
      }
    }
    while (*p == ' ' || *p == '\t') p++;
    if (*p && *p != ',') {
      em_set_err(err, "Invalid page selection: %s", spec);
      free(list);
      return -1;
    }
  }
  if (len == 0) {
    em_set_err(err, "The page selection named no pages.");
    free(list);
    return -1;
  }
  *out = list;
  *n = len;
  return 0;
}

/* ---- text conversion ---- */

static void utf8_put(Sb *b, uint32_t cp) {
  if (cp < 0x80) {
    sb_putc(b, (char)cp);
  } else if (cp < 0x800) {
    sb_putc(b, (char)(0xc0 | (cp >> 6)));
    sb_putc(b, (char)(0x80 | (cp & 0x3f)));
  } else if (cp < 0x10000) {
    sb_putc(b, (char)(0xe0 | (cp >> 12)));
    sb_putc(b, (char)(0x80 | ((cp >> 6) & 0x3f)));
    sb_putc(b, (char)(0x80 | (cp & 0x3f)));
  } else {
    sb_putc(b, (char)(0xf0 | (cp >> 18)));
    sb_putc(b, (char)(0x80 | ((cp >> 12) & 0x3f)));
    sb_putc(b, (char)(0x80 | ((cp >> 6) & 0x3f)));
    sb_putc(b, (char)(0x80 | (cp & 0x3f)));
  }
}

static char *u16_to_utf8(const FPDF_WCHAR *ws, size_t units) {
  Sb b;
  sb_init(&b);
  for (size_t i = 0; i < units; i++) {
    uint32_t cp = ws[i];
    if (cp == 0) break;
    if (cp >= 0xd800 && cp <= 0xdbff && i + 1 < units) {
      uint32_t lo = ws[i + 1];
      if (lo >= 0xdc00 && lo <= 0xdfff) {
        cp = 0x10000 + ((cp - 0xd800) << 10) + (lo - 0xdc00);
        i++;
      } else {
        cp = 0xfffd;
      }
    } else if (cp >= 0xd800 && cp <= 0xdfff) {
      cp = 0xfffd;
    }
    utf8_put(&b, cp);
  }
  if (b.fail || !b.p) {
    sb_free(&b);
    return em_strdup("");
  }
  return b.p; /* NUL-terminated by sb_putc */
}

/* UTF-8 to UTF-16LE, NUL-terminated; *units is the count of code units. */
static FPDF_WCHAR *utf8_to_u16(const char *s, size_t *units) {
  size_t len = strlen(s);
  FPDF_WCHAR *out = (FPDF_WCHAR *)calloc(len * 2 + 2, sizeof(FPDF_WCHAR));
  if (!out) return NULL;
  size_t o = 0;
  for (size_t i = 0; i < len;) {
    unsigned char c = (unsigned char)s[i];
    uint32_t cp;
    if (c < 0x80) {
      cp = c;
      i += 1;
    } else if ((c & 0xe0) == 0xc0 && i + 1 < len) {
      cp = ((uint32_t)(c & 0x1f) << 6) | (s[i + 1] & 0x3f);
      i += 2;
    } else if ((c & 0xf0) == 0xe0 && i + 2 < len) {
      cp = ((uint32_t)(c & 0x0f) << 12) | ((s[i + 1] & 0x3f) << 6) |
           (s[i + 2] & 0x3f);
      i += 3;
    } else if ((c & 0xf8) == 0xf0 && i + 3 < len) {
      cp = ((uint32_t)(c & 0x07) << 18) | ((s[i + 1] & 0x3f) << 12) |
           ((s[i + 2] & 0x3f) << 6) | (s[i + 3] & 0x3f);
      i += 4;
    } else {
      cp = 0xfffd;
      i += 1;
    }
    if (cp >= 0x10000) {
      cp -= 0x10000;
      out[o++] = (FPDF_WCHAR)(0xd800 | (cp >> 10));
      out[o++] = (FPDF_WCHAR)(0xdc00 | (cp & 0x3ff));
    } else {
      out[o++] = (FPDF_WCHAR)cp;
    }
  }
  out[o] = 0;
  if (units) *units = o;
  return out;
}

/* ---- strings from PDFium ---- */

static FPDF_WCHAR *meta_text(FPDF_DOCUMENT doc, const char *tag) {
  unsigned long n = FPDF_GetMetaText(doc, tag, NULL, 0);
  if (n <= 2) return NULL;
  FPDF_WCHAR *buf = (FPDF_WCHAR *)calloc(n / 2 + 1, sizeof(FPDF_WCHAR));
  if (!buf) return NULL;
  unsigned long got = FPDF_GetMetaText(doc, tag, buf, n);
  if (got < 2) {
    free(buf);
    return NULL;
  }
  buf[got / 2 - 1] = 0;
  return buf;
}

static char *annot_field_name(FPDF_FORMHANDLE form, FPDF_ANNOTATION annot) {
  unsigned long n = FPDFAnnot_GetFormFieldName(form, annot, NULL, 0);
  if (n <= 2) return NULL;
  FPDF_WCHAR *buf = (FPDF_WCHAR *)calloc(n / 2 + 1, sizeof(FPDF_WCHAR));
  if (!buf) return NULL;
  unsigned long got = FPDFAnnot_GetFormFieldName(form, annot, buf, n);
  if (got < 2) {
    free(buf);
    return NULL;
  }
  buf[got / 2 - 1] = 0;
  char *name = u16_to_utf8(buf, got / 2 - 1);
  free(buf);
  return name;
}

static char *annot_field_value(FPDF_FORMHANDLE form, FPDF_ANNOTATION annot) {
  unsigned long n = FPDFAnnot_GetFormFieldValue(form, annot, NULL, 0);
  if (n <= 2) return em_strdup("");
  FPDF_WCHAR *buf = (FPDF_WCHAR *)calloc(n / 2 + 1, sizeof(FPDF_WCHAR));
  if (!buf) return em_strdup("");
  unsigned long got = FPDFAnnot_GetFormFieldValue(form, annot, buf, n);
  if (got < 2) {
    free(buf);
    return em_strdup("");
  }
  buf[got / 2 - 1] = 0;
  char *value = u16_to_utf8(buf, got / 2 - 1);
  free(buf);
  return value;
}

static char *annot_option_label(FPDF_FORMHANDLE form, FPDF_ANNOTATION annot,
                                int index) {
  unsigned long n = FPDFAnnot_GetOptionLabel(form, annot, index, NULL, 0);
  if (n <= 2) return NULL;
  FPDF_WCHAR *buf = (FPDF_WCHAR *)calloc(n / 2 + 1, sizeof(FPDF_WCHAR));
  if (!buf) return NULL;
  unsigned long got = FPDFAnnot_GetOptionLabel(form, annot, index, buf, n);
  if (got < 2) {
    free(buf);
    return NULL;
  }
  buf[got / 2 - 1] = 0;
  char *label = u16_to_utf8(buf, got / 2 - 1);
  free(buf);
  return label;
}

static char *annot_export_value(FPDF_FORMHANDLE form, FPDF_ANNOTATION annot) {
  unsigned long n = FPDFAnnot_GetFormFieldExportValue(form, annot, NULL, 0);
  if (n <= 2) return NULL;
  FPDF_WCHAR *buf = (FPDF_WCHAR *)calloc(n / 2 + 1, sizeof(FPDF_WCHAR));
  if (!buf) return NULL;
  unsigned long got =
      FPDFAnnot_GetFormFieldExportValue(form, annot, buf, n);
  if (got < 2) {
    free(buf);
    return NULL;
  }
  buf[got / 2 - 1] = 0;
  char *value = u16_to_utf8(buf, got / 2 - 1);
  free(buf);
  return value;
}

static const char *field_type_name(int type) {
  switch (type) {
    case FPDF_FORMFIELD_TEXTFIELD:
      return "text";
    case FPDF_FORMFIELD_CHECKBOX:
      return "checkbox";
    case FPDF_FORMFIELD_RADIOBUTTON:
      return "radio";
    case FPDF_FORMFIELD_COMBOBOX:
      return "combobox";
    case FPDF_FORMFIELD_LISTBOX:
      return "listbox";
    case FPDF_FORMFIELD_PUSHBUTTON:
      return "button";
    case FPDF_FORMFIELD_SIGNATURE:
      return "signature";
    default:
      return "unknown";
  }
}

/* ---- saving ---- */

typedef struct {
  FPDF_FILEWRITE base;
  FILE *f;
  int ok;
} FileWrite;

static int file_write_block(FPDF_FILEWRITE *self, const void *data,
                            unsigned long size) {
  FileWrite *w = (FileWrite *)self;
  if (!w->ok) return 0;
  if (size && fwrite(data, 1, size, w->f) != size) {
    w->ok = 0;
    return 0;
  }
  return 1;
}

static int ensure_parent(const char *path, char **err) {
  const char *slash = NULL;
  for (const char *p = path; *p; p++) {
    if (*p == '/' || *p == '\\') slash = p;
  }
  if (!slash) return 0;
  size_t n = (size_t)(slash - path);
  if (n == 0) return 0;
  char *dir = (char *)malloc(n + 1);
  if (!dir) {
    em_set_err(err, "Out of memory.");
    return -1;
  }
  memcpy(dir, path, n);
  dir[n] = '\0';
  int r = em_mkdirs(dir, err);
  free(dir);
  return r;
}

static int pdf_save(FPDF_DOCUMENT doc, const char *path, char **err) {
  if (ensure_parent(path, err) != 0) return -1;
  FileWrite w;
  memset(&w, 0, sizeof(w));
  w.base.version = 1;
  w.base.WriteBlock = file_write_block;
  w.f = fopen(path, "wb");
  if (!w.f) {
    em_set_err(err, "Cannot write %s: %s", path, strerror(errno));
    return -1;
  }
  w.ok = 1;
  int saved = FPDF_SaveAsCopy(doc, &w.base, 0);
  int closed = fclose(w.f);
  if (!saved || !w.ok || closed != 0) {
    em_set_err(err, "Cannot save %s.", path);
    return -1;
  }
  return 0;
}

static void finish_ok(Sb *out, Sb *res) {
  if (res->fail) {
    reply_fail(out, "Out of memory.");
    return;
  }
  reply_ok_begin(out);
  if (res->p) sb_putn(out, res->p, res->len);
  reply_ok_end(out);
}

/* ---- pdf.info ---- */

static int pdf_info(const Json *j, Sb *out) {
  char *path = NULL;
  if (json_get_str(j, j->root, "path", &path) != 0 || !path) {
    reply_fail(out, "pdf.info needs a path.");
    return 0;
  }
  char *err = NULL;
  PdfDoc doc;
  if (pdf_open(path, &doc, &err) != 0) {
    free(path);
    reply_fail_take(out, err);
    return 0;
  }
  Sb res;
  sb_init(&res);
  int pages = FPDF_GetPageCount(doc.doc);
  sb_printf(&res, "{\"pages\":%d,\"page_sizes\":[", pages);
  int shown = pages > 100 ? 100 : pages;
  for (int i = 0; i < shown; i++) {
    FPDF_PAGE page = FPDF_LoadPage(doc.doc, i);
    if (!page) continue;
    double w = FPDF_GetPageWidthF(page);
    double h = FPDF_GetPageHeightF(page);
    FPDF_ClosePage(page);
    if (i) sb_putc(&res, ',');
    sb_printf(&res, "{\"width\":%.2f,\"height\":%.2f}", w, h);
  }
  sb_puts(&res, "],\"page_sizes_truncated\":");
  sb_puts(&res, pages > shown ? "true" : "false");

  sb_puts(&res, ",\"metadata\":{");
  static const char *meta_keys[] = {
      "Title", "Author", "Subject", "Keywords",
      "Creator", "Producer", "CreationDate", "ModDate"};
  static const char *meta_names[] = {
      "title", "author", "subject", "keywords",
      "creator", "producer", "creation_date", "modification_date"};
  for (int i = 0; i < 8; i++) {
    if (i) sb_putc(&res, ',');
    sb_json_str(&res, meta_names[i]);
    sb_putc(&res, ':');
    FPDF_WCHAR *text = meta_text(doc.doc, meta_keys[i]);
    if (text) {
      size_t bytes = 0;
      while (text[bytes]) bytes++;
      sb_json_u16(&res, (const uint16_t *)text, bytes);
      free(text);
    } else {
      sb_puts(&res, "\"\"");
    }
  }
  sb_puts(&res, "}");

  /* Form fields, where the document has a form. */
  sb_puts(&res, ",\"form_fields\":[");
  FPDF_FORMHANDLE form = FPDFDOC_InitFormFillEnvironment(doc.doc, form_info());
  if (form) {
    int first = 1;
    for (int i = 0; i < pages; i++) {
      FPDF_PAGE page = FPDF_LoadPage(doc.doc, i);
      if (!page) continue;
      FORM_OnAfterLoadPage(page, form);
      int count = FPDFPage_GetAnnotCount(page);
      for (int a = 0; a < count; a++) {
        FPDF_ANNOTATION annot = FPDFPage_GetAnnot(page, a);
        if (!annot) continue;
        char *name = annot_field_name(form, annot);
        if (name && name[0]) {
          char *value = annot_field_value(form, annot);
          int type = FPDFAnnot_GetFormFieldType(form, annot);
          if (!first) sb_putc(&res, ',');
          first = 0;
          sb_puts(&res, "{\"name\":");
          sb_json_str(&res, name);
          sb_puts(&res, ",\"type\":");
          sb_json_str(&res, field_type_name(type));
          sb_puts(&res, ",\"value\":");
          sb_json_str(&res, value ? value : "");
          sb_putc(&res, '}');
          free(value);
        }
        free(name);
        FPDFPage_CloseAnnot(annot);
      }
      FORM_OnBeforeClosePage(page, form);
      FPDF_ClosePage(page);
    }
    FPDFDOC_ExitFormFillEnvironment(form);
  }
  sb_puts(&res, "]}");

  pdf_close(&doc);
  free(path);
  if (em_cancelled()) {
    reply_cancel(out);
  } else {
    finish_ok(out, &res);
  }
  sb_free(&res);
  return 0;
}

/* ---- pdf.extract_text ---- */

static int pdf_extract_text(const Json *j, Sb *out) {
  char *path = NULL;
  if (json_get_str(j, j->root, "path", &path) != 0 || !path) {
    reply_fail(out, "pdf.extract_text needs a path.");
    return 0;
  }
  char *spec = NULL;
  json_get_str(j, j->root, "pages", &spec);
  char *err = NULL;
  PdfDoc doc;
  if (pdf_open(path, &doc, &err) != 0) {
    free(spec);
    free(path);
    reply_fail_take(out, err);
    return 0;
  }
  int pages = FPDF_GetPageCount(doc.doc);
  int *selected = NULL;
  int count = 0;
  if (parse_pages(spec, pages, &selected, &count, &err) != 0) {
    pdf_close(&doc);
    free(spec);
    free(path);
    reply_fail_take(out, err);
    return 0;
  }
  Sb text;
  sb_init(&text);
  for (int i = 0; i < count; i++) {
    if (em_cancelled()) break;
    FPDF_PAGE page = FPDF_LoadPage(doc.doc, selected[i]);
    if (!page) continue;
    FPDF_TEXTPAGE tp = FPDFText_LoadPage(page);
    if (tp) {
      int nchars = FPDFText_CountChars(tp);
      if (nchars > 0) {
        unsigned short *ws =
            (unsigned short *)calloc((size_t)nchars + 1, sizeof(unsigned short));
        if (ws) {
          int got = FPDFText_GetText(tp, 0, nchars, ws);
          int units = got > 0 ? got - 1 : nchars;
          for (int k = 0; k < units; k++) {
            uint32_t cp = ws[k];
            if (cp == 0) continue;
            if (cp >= 0xd800 && cp <= 0xdbff && k + 1 < units) {
              uint32_t lo = ws[k + 1];
              if (lo >= 0xdc00 && lo <= 0xdfff) {
                cp = 0x10000 + ((cp - 0xd800) << 10) + (lo - 0xdc00);
                k++;
              } else {
                cp = 0xfffd;
              }
            } else if (cp >= 0xd800 && cp <= 0xdfff) {
              cp = 0xfffd;
            }
            utf8_put(&text, cp);
          }
          free(ws);
        }
      }
      FPDFText_ClosePage(tp);
    }
    FPDF_ClosePage(page);
    if (i + 1 < count) utf8_put(&text, 0x0c);
  }
  free(selected);
  pdf_close(&doc);
  free(spec);
  free(path);

  if (em_cancelled()) {
    sb_free(&text);
    reply_cancel(out);
    return 0;
  }
  Sb res;
  sb_init(&res);
  sb_puts(&res, "{\"text\":");
  sb_json_strn(&res, text.p ? text.p : "", text.len);
  sb_printf(&res, ",\"pages\":%d}", count);
  sb_free(&text);
  finish_ok(out, &res);
  sb_free(&res);
  return 0;
}

/* ---- pdf.render ---- */

static int pdf_render(const Json *j, Sb *out) {
  char *path = NULL, *out_dir = NULL, *spec = NULL, *format = NULL;
  if (json_get_str(j, j->root, "path", &path) != 0 || !path) {
    reply_fail(out, "pdf.render needs a path.");
    return 0;
  }
  if (json_get_str(j, j->root, "out_dir", &out_dir) != 0 || !out_dir) {
    free(path);
    reply_fail(out, "pdf.render needs out_dir.");
    return 0;
  }
  json_get_str(j, j->root, "pages", &spec);
  json_get_str(j, j->root, "format", &format);
  int dpi = json_int(j, json_get(j, j->root, "dpi"), 150);
  if (dpi < 72) dpi = 72;
  if (dpi > 600) dpi = 600;
  const char *f = format ? format : "png";
  const char *encoder = NULL;
  const char *ext = NULL;
  if (!strcmp(f, "png")) {
    encoder = "png";
    ext = "png";
  } else if (!strcmp(f, "jpeg") || !strcmp(f, "jpg")) {
    encoder = "jpeg";
    ext = "jpg";
  } else {
    reply_fail(out, "Unsupported render format: %s (png or jpeg).", f);
    free(path);
    free(out_dir);
    free(spec);
    free(format);
    return 0;
  }

  char *err = NULL;
  if (em_mkdirs(out_dir, &err) != 0) {
    reply_fail_take(out, err);
    free(path);
    free(out_dir);
    free(spec);
    free(format);
    return 0;
  }
  PdfDoc doc;
  if (pdf_open(path, &doc, &err) != 0) {
    reply_fail_take(out, err);
    free(path);
    free(out_dir);
    free(spec);
    free(format);
    return 0;
  }
  int pages = FPDF_GetPageCount(doc.doc);
  int *selected = NULL;
  int count = 0;
  if (parse_pages(spec, pages, &selected, &count, &err) != 0) {
    pdf_close(&doc);
    reply_fail_take(out, err);
    free(path);
    free(out_dir);
    free(spec);
    free(format);
    return 0;
  }
  Sb files;
  sb_init(&files);
  int written = 0;
  char *failure = NULL;
  for (int i = 0; i < count && !failure; i++) {
    if (em_cancelled()) break;
    FPDF_PAGE page = FPDF_LoadPage(doc.doc, selected[i]);
    if (!page) continue;
    double wpt = FPDF_GetPageWidthF(page);
    double hpt = FPDF_GetPageHeightF(page);
    int pw = (int)ceil(wpt * dpi / 72.0);
    int ph = (int)ceil(hpt * dpi / 72.0);
    if (pw < 1) pw = 1;
    if (ph < 1) ph = 1;
    if (pw > 20000 || ph > 20000 || (double)pw * ph > 4.0e8) {
      FPDF_ClosePage(page);
      em_set_err(&failure,
                 "Page %d at %d dpi is too large to render (%dx%d).", selected[i] + 1,
                 dpi, pw, ph);
      break;
    }
    FPDF_BITMAP bm = FPDFBitmap_CreateEx(pw, ph, FPDFBitmap_BGRA, NULL, 0);
    if (!bm) {
      FPDF_ClosePage(page);
      em_set_err(&failure, "Cannot allocate a %dx%d bitmap.", pw, ph);
      break;
    }
    FPDFBitmap_FillRect(bm, 0, 0, pw, ph, 0xFFFFFFFF);
    FPDF_RenderPageBitmap(bm, page, 0, 0, pw, ph, 0, FPDF_ANNOT);
    FPDF_ClosePage(page);
    uint8_t *src = (uint8_t *)FPDFBitmap_GetBuffer(bm);
    int stride = FPDFBitmap_GetStride(bm);
    uint8_t *rgba = (uint8_t *)malloc((size_t)pw * (size_t)ph * 4);
    if (!rgba) {
      FPDFBitmap_Destroy(bm);
      em_set_err(&failure, "Out of memory.");
      break;
    }
    for (int y = 0; y < ph; y++) {
      const uint8_t *row = src + (size_t)y * (size_t)stride;
      uint8_t *dst = rgba + (size_t)y * (size_t)pw * 4;
      for (int x = 0; x < pw; x++) {
        dst[x * 4 + 0] = row[x * 4 + 2];
        dst[x * 4 + 1] = row[x * 4 + 1];
        dst[x * 4 + 2] = row[x * 4 + 0];
        dst[x * 4 + 3] = row[x * 4 + 3];
      }
    }
    FPDFBitmap_Destroy(bm);
    char name[64];
    snprintf(name, sizeof(name), "page-%d.%s", selected[i] + 1, ext);
    char *file = em_join_path(out_dir, name);
    if (!file) {
      free(rgba);
      em_set_err(&failure, "Out of memory.");
      break;
    }
    char *ierr = NULL;
    if (em_encode_image(file, encoder, 90, rgba, pw, ph, &ierr) != 0) {
      failure = ierr;
      free(file);
      free(rgba);
      break;
    }
    free(rgba);
    if (written) sb_putc(&files, ',');
    sb_json_str(&files, file);
    written++;
    free(file);
  }
  free(selected);
  pdf_close(&doc);
  free(path);
  free(out_dir);
  free(spec);
  free(format);

  if (failure) {
    sb_free(&files);
    reply_fail_take(out, failure);
    return 0;
  }
  if (em_cancelled()) {
    sb_free(&files);
    reply_cancel(out);
    return 0;
  }
  Sb res;
  sb_init(&res);
  sb_printf(&res, "{\"files\":[%s],\"pages\":%d}",
            files.p ? files.p : "", written);
  sb_free(&files);
  finish_ok(out, &res);
  sb_free(&res);
  return 0;
}

/* ---- pdf.merge ---- */

static int pdf_merge(const Json *j, Sb *out) {
  int inputs_tok = json_get(j, j->root, "inputs");
  int ninputs = json_array_len(j, inputs_tok);
  char *output = NULL;
  if (ninputs < 2 || json_get_str(j, j->root, "output", &output) != 0 ||
      !output) {
    reply_fail(out, "pdf.merge needs inputs (two or more PDFs) and output.");
    free(output);
    return 0;
  }
  FPDF_DOCUMENT merged = FPDF_CreateNewDocument();
  if (!merged) {
    free(output);
    reply_fail(out, "Cannot create a PDF document.");
    return 0;
  }
  int index = 0;
  char *failure = NULL;
  for (int i = 0; i < ninputs && !failure; i++) {
    if (em_cancelled()) break;
    int tok = json_array_at(j, inputs_tok, i);
    char *input = NULL;
    if (json_string_dup(j, tok, &input) != 0 || !input) continue;
    PdfDoc src;
    char *err = NULL;
    if (pdf_open(input, &src, &err) != 0) {
      failure = err;
      free(input);
      break;
    }
    int pages = FPDF_GetPageCount(src.doc);
    if (!FPDF_ImportPages(merged, src.doc, NULL, index)) {
      failure = em_strfmt("Cannot import pages from %s.", input);
    }
    index += pages;
    pdf_close(&src);
    free(input);
  }
  if (!failure && !em_cancelled()) {
    char *err = NULL;
    if (pdf_save(merged, output, &err) != 0) failure = err;
  }
  FPDF_CloseDocument(merged);
  if (failure) {
    free(output);
    reply_fail_take(out, failure);
    return 0;
  }
  if (em_cancelled()) {
    free(output);
    reply_cancel(out);
    return 0;
  }
  Sb res;
  sb_init(&res);
  sb_puts(&res, "{\"output\":");
  sb_json_str(&res, output);
  sb_printf(&res, ",\"pages\":%d}", index);
  finish_ok(out, &res);
  sb_free(&res);
  free(output);
  return 0;
}

/* ---- pdf.split ---- */

static int pdf_split(const Json *j, Sb *out) {
  char *path = NULL, *out_dir = NULL, *spec = NULL;
  if (json_get_str(j, j->root, "path", &path) != 0 || !path ||
      json_get_str(j, j->root, "out_dir", &out_dir) != 0 || !out_dir) {
    reply_fail(out, "pdf.split needs path and out_dir.");
    free(path);
    free(out_dir);
    return 0;
  }
  json_get_str(j, j->root, "pages", &spec);
  char *err = NULL;
  if (em_mkdirs(out_dir, &err) != 0) {
    reply_fail_take(out, err);
    free(path);
    free(out_dir);
    free(spec);
    return 0;
  }
  PdfDoc doc;
  if (pdf_open(path, &doc, &err) != 0) {
    reply_fail_take(out, err);
    free(path);
    free(out_dir);
    free(spec);
    return 0;
  }
  int pages = FPDF_GetPageCount(doc.doc);
  int *selected = NULL;
  int count = 0;
  if (parse_pages(spec, pages, &selected, &count, &err) != 0) {
    pdf_close(&doc);
    reply_fail_take(out, err);
    free(path);
    free(out_dir);
    free(spec);
    return 0;
  }
  Sb files;
  sb_init(&files);
  int written = 0;
  char *failure = NULL;
  for (int i = 0; i < count && !failure; i++) {
    if (em_cancelled()) break;
    FPDF_DOCUMENT part = FPDF_CreateNewDocument();
    if (!part) {
      failure = em_strdup("Cannot create a PDF document.");
      break;
    }
    char range[32];
    snprintf(range, sizeof(range), "%d", selected[i] + 1);
    if (!FPDF_ImportPages(part, doc.doc, range, 0)) {
      FPDF_CloseDocument(part);
      failure = em_strfmt("Cannot copy page %d.", selected[i] + 1);
      break;
    }
    char name[64];
    snprintf(name, sizeof(name), "page-%d.pdf", selected[i] + 1);
    char *file = em_join_path(out_dir, name);
    if (!file) {
      FPDF_CloseDocument(part);
      failure = em_strdup("Out of memory.");
      break;
    }
    char *serr = NULL;
    if (pdf_save(part, file, &serr) != 0) {
      failure = serr;
      free(file);
      FPDF_CloseDocument(part);
      break;
    }
    FPDF_CloseDocument(part);
    if (written) sb_putc(&files, ',');
    sb_json_str(&files, file);
    written++;
    free(file);
  }
  free(selected);
  pdf_close(&doc);
  free(path);
  free(out_dir);
  free(spec);
  if (failure) {
    sb_free(&files);
    reply_fail_take(out, failure);
    return 0;
  }
  if (em_cancelled()) {
    sb_free(&files);
    reply_cancel(out);
    return 0;
  }
  Sb res;
  sb_init(&res);
  sb_printf(&res, "{\"files\":[%s],\"pages\":%d}",
            files.p ? files.p : "", written);
  sb_free(&files);
  finish_ok(out, &res);
  sb_free(&res);
  return 0;
}

/* ---- pdf.fill_form ---- */

static int case_is(const char *s, const char *word) {
  return em_ends_with_ci(s, word) && strlen(s) == strlen(word);
}

static int truthy(const char *s) {
  if (!s) return 0;
  return case_is(s, "true") || case_is(s, "1") || case_is(s, "yes") ||
         case_is(s, "on") || case_is(s, "checked") || case_is(s, "x");
}

static int field_index_of(const Json *j, int fields, const char *name) {
  int n = json_object_len(j, fields);
  for (int i = 0; i < n; i++) {
    char *key = NULL;
    int value = -1;
    if (json_key_dup(j, fields, i, &key, &value) != 0 || !key) continue;
    int match = strcmp(key, name) == 0;
    free(key);
    if (match) return i;
  }
  return -1;
}

static int pdf_fill_form(const Json *j, Sb *out) {
  char *path = NULL, *output = NULL;
  int fields = json_get(j, j->root, "fields");
  if (json_get_str(j, j->root, "path", &path) != 0 || !path ||
      json_get_str(j, j->root, "output", &output) != 0 || !output ||
      fields < 0 || json_object_len(j, fields) == 0) {
    reply_fail(out, "pdf.fill_form needs path, fields and output.");
    free(path);
    free(output);
    return 0;
  }
  int flatten = json_bool(j, json_get(j, j->root, "flatten"), 0);
  char *err = NULL;
  PdfDoc doc;
  if (pdf_open(path, &doc, &err) != 0) {
    reply_fail_take(out, err);
    free(path);
    free(output);
    return 0;
  }
  FPDF_FORMHANDLE form = FPDFDOC_InitFormFillEnvironment(doc.doc, form_info());
  if (!form) {
    pdf_close(&doc);
    free(path);
    free(output);
    reply_fail(out, "Cannot initialise the form filler.");
    return 0;
  }
  int nfields = json_object_len(j, fields);
  int pages = FPDF_GetPageCount(doc.doc);
  char **matched = (char **)calloc((size_t)nfields, sizeof(char *));
  int filled = 0;
  char *failure = NULL;

  for (int p = 0; p < pages && !failure; p++) {
    if (em_cancelled()) break;
    FPDF_PAGE page = FPDF_LoadPage(doc.doc, p);
    if (!page) continue;
    FORM_OnAfterLoadPage(page, form);
    int count = FPDFPage_GetAnnotCount(page);
    for (int a = 0; a < count; a++) {
      FPDF_ANNOTATION annot = FPDFPage_GetAnnot(page, a);
      if (!annot) continue;
      char *name = annot_field_name(form, annot);
      if (!name || !name[0]) {
        free(name);
        FPDFPage_CloseAnnot(annot);
        continue;
      }
      int fi = field_index_of(j, fields, name);
      if (fi < 0) {
        free(name);
        FPDFPage_CloseAnnot(annot);
        continue;
      }
      char *val = NULL;
      int vtok = -1;
      if (json_key_dup(j, fields, fi, &val, &vtok) != 0) val = NULL;
      char *value = NULL;
      json_scalar_dup(j, vtok, &value);
      if (!value) value = em_strdup("");
      int type = FPDFAnnot_GetFormFieldType(form, annot);
      int ok = 0;

      if (type == FPDF_FORMFIELD_TEXTFIELD ||
          type == FPDF_FORMFIELD_COMBOBOX) {
        int use_options = 0;
        int option_index = -1;
        if (type == FPDF_FORMFIELD_COMBOBOX) {
          int nopt = FPDFAnnot_GetOptionCount(form, annot);
          for (int k = 0; k < nopt; k++) {
            char *label = annot_option_label(form, annot, k);
            if (label && strcmp(label, value) == 0) {
              option_index = k;
              use_options = 1;
            }
            free(label);
            if (use_options) break;
          }
        }
        if (use_options) {
          if (FORM_SetFocusedAnnot(form, annot)) {
            ok = FORM_SetIndexSelected(form, page, option_index, 1);
            FORM_ForceToKillFocus(form);
          }
        } else {
          size_t units = 0;
          FPDF_WCHAR *ws = utf8_to_u16(value, &units);
          if (ws) {
            if (FORM_SetFocusedAnnot(form, annot)) {
              FORM_SelectAllText(form, page);
              FORM_ReplaceSelection(form, page, ws);
              FORM_ForceToKillFocus(form);
              ok = 1;
            }
            free(ws);
          }
        }
      } else if (type == FPDF_FORMFIELD_LISTBOX) {
        int nopt = FPDFAnnot_GetOptionCount(form, annot);
        int option_index = -1;
        for (int k = 0; k < nopt; k++) {
          char *label = annot_option_label(form, annot, k);
          if (label && strcmp(label, value) == 0) option_index = k;
          free(label);
          if (option_index >= 0) break;
        }
        if (option_index >= 0) {
          if (FORM_SetFocusedAnnot(form, annot)) {
            ok = FORM_SetIndexSelected(form, page, option_index, 1);
            FORM_ForceToKillFocus(form);
          }
        }
      } else if (type == FPDF_FORMFIELD_CHECKBOX ||
                 type == FPDF_FORMFIELD_RADIOBUTTON) {
        int want = truthy(value);
        char *export_value = annot_export_value(form, annot);
        if (export_value && strcmp(export_value, value) == 0) want = 1;
        free(export_value);
        int checked = FPDFAnnot_IsChecked(form, annot);
        if (!!want != !!checked) {
          FS_RECTF rect;
          if (FPDFAnnot_GetRect(annot, &rect)) {
            double cx = ((double)rect.left + (double)rect.right) / 2.0;
            double cy = ((double)rect.top + (double)rect.bottom) / 2.0;
            FORM_OnLButtonDown(form, page, 0, cx, cy);
            FORM_OnLButtonUp(form, page, 0, cx, cy);
            FORM_ForceToKillFocus(form);
            ok = 1;
          }
        } else {
          ok = 1;
        }
      }

      if (ok && !matched[fi]) {
        matched[fi] = name;
        filled++;
      } else {
        free(name);
      }
      free(value);
      free(val);
      FPDFPage_CloseAnnot(annot);
    }
    if (flatten && !failure) {
      if (FPDFPage_Flatten(page, FLAT_NORMALDISPLAY) == FLATTEN_FAIL) {
        failure = em_strfmt("Cannot flatten page %d.", p + 1);
      }
    }
    FORM_OnBeforeClosePage(page, form);
    FPDF_ClosePage(page);
  }

  if (!failure && !em_cancelled()) {
    char *serr = NULL;
    if (pdf_save(doc.doc, output, &serr) != 0) failure = serr;
  }
  FPDFDOC_ExitFormFillEnvironment(form);
  pdf_close(&doc);

  if (failure) {
    for (int i = 0; i < nfields; i++) free(matched[i]);
    free(matched);
    free(path);
    free(output);
    reply_fail_take(out, failure);
    return 0;
  }
  if (em_cancelled()) {
    for (int i = 0; i < nfields; i++) free(matched[i]);
    free(matched);
    free(path);
    free(output);
    reply_cancel(out);
    return 0;
  }

  Sb res;
  sb_init(&res);
  sb_puts(&res, "{\"output\":");
  sb_json_str(&res, output);
  sb_printf(&res, ",\"filled\":%d,\"missing\":[", filled);
  int missing = 0;
  for (int i = 0; i < nfields; i++) {
    if (matched[i]) continue;
    char *key = NULL;
    int v = -1;
    if (json_key_dup(j, fields, i, &key, &v) == 0 && key) {
      if (missing) sb_putc(&res, ',');
      sb_json_str(&res, key);
      missing++;
      free(key);
    }
  }
  sb_puts(&res, "]}");
  for (int i = 0; i < nfields; i++) free(matched[i]);
  free(matched);
  free(path);
  free(output);
  finish_ok(out, &res);
  sb_free(&res);
  return 0;
}

/* ---- pdf.create ---- */

static int pdf_create(const Json *j, Sb *out) {
  char *output = NULL;
  int layout = json_get(j, j->root, "layout");
  int npages = json_array_len(j, layout);
  if (json_get_str(j, j->root, "output", &output) != 0 || !output ||
      npages == 0) {
    reply_fail(out, "pdf.create needs output and layout.");
    free(output);
    return 0;
  }
  FPDF_DOCUMENT doc = FPDF_CreateNewDocument();
  if (!doc) {
    free(output);
    reply_fail(out, "Cannot create a PDF document.");
    return 0;
  }
  char *failure = NULL;
  for (int i = 0; i < npages && !failure; i++) {
    if (em_cancelled()) break;
    int page_tok = json_array_at(j, layout, i);
    double width = json_double(j, json_get(j, page_tok, "width"), 612.0);
    double height = json_double(j, json_get(j, page_tok, "height"), 792.0);
    if (width < 1) width = 612.0;
    if (height < 1) height = 792.0;
    FPDF_PAGE page = FPDFPage_New(doc, i, width, height);
    if (!page) {
      failure = em_strfmt("Cannot create page %d.", i + 1);
      break;
    }
    int items = json_get(j, page_tok, "items");
    int nitems = json_array_len(j, items);
    for (int k = 0; k < nitems && !failure; k++) {
      int item = json_array_at(j, items, k);
      char *type = NULL;
      json_get_str(j, item, "type", &type);
      if (!type) {
        failure = em_strdup("Each layout item needs a type (text or image).");
        break;
      }
      if (!strcmp(type, "text")) {
        char *text = NULL;
        char *font = NULL;
        if (json_get_str(j, item, "text", &text) != 0 || !text) {
          failure = em_strdup("A text item needs text.");
          free(type);
          break;
        }
        json_get_str(j, item, "font", &font);
        const char *font_name = font ? font : "Helvetica";
        double x = json_double(j, json_get(j, item, "x"), 72.0);
        double y = json_double(j, json_get(j, item, "y"), 72.0);
        double size = json_double(j, json_get(j, item, "size"), 12.0);
        if (size < 1) size = 12.0;
        FPDF_FONT f = FPDFText_LoadStandardFont(doc, font_name);
        if (!f) {
          failure = em_strfmt("Unknown standard font: %s.", font_name);
          free(text);
          free(font);
          free(type);
          break;
        }
        FPDF_PAGEOBJECT obj =
            FPDFPageObj_CreateTextObj(doc, f, (float)size);
        FPDFFont_Close(f);
        if (!obj) {
          failure = em_strdup("Cannot create a text object.");
          free(text);
          free(font);
          free(type);
          break;
        }
        size_t units = 0;
        FPDF_WCHAR *ws = utf8_to_u16(text, &units);
        int set = ws ? FPDFText_SetText(obj, ws) : 0;
        free(ws);
        if (!set) {
          FPDFPageObj_Destroy(obj);
          failure = em_strdup("Cannot set the text.");
          free(text);
          free(font);
          free(type);
          break;
        }
        FPDFPageObj_SetFillColor(obj, 0, 0, 0, 255);
        FPDFPageObj_Transform(obj, 1, 0, 0, 1, x, height - y);
        FPDFPage_InsertObject(page, obj);
        free(text);
        free(font);
      } else if (!strcmp(type, "image")) {
        char *image_path = NULL;
        if (json_get_str(j, item, "path", &image_path) != 0 || !image_path) {
          failure = em_strdup("An image item needs path.");
          free(type);
          break;
        }
        EmImage img;
        memset(&img, 0, sizeof(img));
        char *ierr = NULL;
        if (em_decode_image(image_path, &img, &ierr) != 0) {
          failure = ierr;
          free(image_path);
          free(type);
          break;
        }
        double x = json_double(j, json_get(j, item, "x"), 0.0);
        double y = json_double(j, json_get(j, item, "y"), 0.0);
        double w = json_double(j, json_get(j, item, "width"),
                               (double)img.width);
        double h = json_double(j, json_get(j, item, "height"),
                               (double)img.height);
        if (w < 1) w = (double)img.width;
        if (h < 1) h = (double)img.height;
        FPDF_BITMAP bm =
            FPDFBitmap_CreateEx(img.width, img.height, FPDFBitmap_BGRA, NULL, 0);
        if (!bm) {
          em_image_free(&img);
          failure = em_strdup("Cannot allocate an image bitmap.");
          free(image_path);
          free(type);
          break;
        }
        uint8_t *buf = (uint8_t *)FPDFBitmap_GetBuffer(bm);
        int stride = FPDFBitmap_GetStride(bm);
        for (int row = 0; row < img.height; row++) {
          const uint8_t *src = img.rgba + (size_t)row * img.width * 4;
          uint8_t *dst = buf + (size_t)row * (size_t)stride;
          for (int col = 0; col < img.width; col++) {
            dst[col * 4 + 0] = src[col * 4 + 2];
            dst[col * 4 + 1] = src[col * 4 + 1];
            dst[col * 4 + 2] = src[col * 4 + 0];
            dst[col * 4 + 3] = src[col * 4 + 3];
          }
        }
        em_image_free(&img);
        FPDF_PAGEOBJECT obj = FPDFPageObj_NewImageObj(doc);
        if (!obj) {
          FPDFBitmap_Destroy(bm);
          failure = em_strdup("Cannot create an image object.");
          free(image_path);
          free(type);
          break;
        }
        FPDFImageObj_SetBitmap(&page, 1, obj, bm);
        FPDFImageObj_SetMatrix(obj, w, 0, 0, h, x, height - (y + h));
        FPDFPage_InsertObject(page, obj);
        FPDFBitmap_Destroy(bm);
        free(image_path);
      } else {
        failure = em_strfmt("Unknown layout item type: %s.", type);
      }
      free(type);
    }
    if (!failure && !FPDFPage_GenerateContent(page)) {
      failure = em_strfmt("Cannot generate page %d's content.", i + 1);
    }
    FPDF_ClosePage(page);
  }
  if (!failure && !em_cancelled()) {
    char *err = NULL;
    if (pdf_save(doc, output, &err) != 0) failure = err;
  }
  FPDF_CloseDocument(doc);
  if (failure) {
    free(output);
    reply_fail_take(out, failure);
    return 0;
  }
  if (em_cancelled()) {
    free(output);
    reply_cancel(out);
    return 0;
  }
  Sb res;
  sb_init(&res);
  sb_puts(&res, "{\"output\":");
  sb_json_str(&res, output);
  sb_printf(&res, ",\"pages\":%d}", npages);
  finish_ok(out, &res);
  sb_free(&res);
  free(output);
  return 0;
}

/* ---- dispatch ---- */

int op_pdf(const char *action, const Json *j, Sb *out) {
  pdf_init();
  if (!strcmp(action, "info")) return pdf_info(j, out);
  if (!strcmp(action, "extract_text")) return pdf_extract_text(j, out);
  if (!strcmp(action, "render")) return pdf_render(j, out);
  if (!strcmp(action, "merge")) return pdf_merge(j, out);
  if (!strcmp(action, "split")) return pdf_split(j, out);
  if (!strcmp(action, "fill_form")) return pdf_fill_form(j, out);
  if (!strcmp(action, "create")) return pdf_create(j, out);
  reply_fail(out, "Unknown pdf action: %s", action);
  return 0;
}
