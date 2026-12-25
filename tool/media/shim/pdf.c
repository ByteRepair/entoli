/* PDF operations over PDFium's public C API: info, extract_text, render and
 * merge. No encryption, signing or JavaScript. */
#include "shim.h"

#include <fpdf_doc.h>
#include <fpdf_edit.h>
#include <fpdf_ppo.h>
#include <fpdf_save.h>
#include <fpdf_text.h>
#include <fpdfview.h>

#define FAIL(...) do { em_set_err(&err, __VA_ARGS__); goto done; } while (0)

static int g_pdf_ready = 0;

static void pdf_init(void) {
  if (g_pdf_ready) return;
  FPDF_LIBRARY_CONFIG cfg;
  memset(&cfg, 0, sizeof(cfg));
  cfg.version = 2;
  FPDF_InitLibraryWithConfig(&cfg);
  g_pdf_ready = 1;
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
  if (out->doc) return 0;
  unsigned long e = FPDF_GetLastError();
  free(out->buf);
  out->buf = NULL;
  if (e == FPDF_ERR_PASSWORD)
    em_set_err(err, "%s is password-protected; encrypted PDFs are not supported.", path);
  else if (e == FPDF_ERR_SECURITY)
    em_set_err(err, "%s uses a security scheme this build cannot read.", path);
  else if (e == FPDF_ERR_FORMAT)
    em_set_err(err, "%s is not a PDF.", path);
  else
    em_set_err(err, "Cannot open %s as a PDF (error %lu).", path, e);
  return -1;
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
    if (!p) { em_set_err(err, "Out of memory."); return -1; }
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
  if (count <= 0) { em_set_err(err, "The document has no pages."); return -1; }
  int *list = NULL, len = 0, cap = 0;
  if (!spec || !spec[0]) {
    for (int i = 0; i < count; i++)
      if (append_page(&list, &len, &cap, i, err) != 0) goto fail;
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
    if (end == p) { em_set_err(err, "Invalid page selection: %s", spec); goto fail; }
    long b = a;
    p = end;
    while (*p == ' ' || *p == '\t') p++;
    if (*p == '-') {
      p++;
      while (*p == ' ' || *p == '\t') p++;
      b = strtol(p, &end, 10);
      if (end == p) { em_set_err(err, "Invalid page range: %s", spec); goto fail; }
      p = end;
    }
    if (a < 1 || b < a || b > count) {
      em_set_err(err, "Pages %ld-%ld are outside the document's 1-%d.", a, b, count);
      goto fail;
    }
    for (long page = a; page <= b; page++)
      if (append_page(&list, &len, &cap, (int)(page - 1), err) != 0) goto fail;
    while (*p == ' ' || *p == '\t') p++;
    if (*p && *p != ',') {
      em_set_err(err, "Invalid page selection: %s", spec);
      goto fail;
    }
  }
  if (len == 0) { em_set_err(err, "The page selection named no pages."); goto fail; }
  *out = list;
  *n = len;
  return 0;
fail:
  free(list);
  return -1;
}

/* ---- strings from PDFium ---- */

static FPDF_WCHAR *meta_text(FPDF_DOCUMENT doc, const char *tag) {
  unsigned long n = FPDF_GetMetaText(doc, tag, NULL, 0);
  if (n <= 2) return NULL;
  FPDF_WCHAR *buf = (FPDF_WCHAR *)calloc(n / 2 + 1, sizeof(FPDF_WCHAR));
  if (!buf) return NULL;
  unsigned long got = FPDF_GetMetaText(doc, tag, buf, n);
  if (got < 2) { free(buf); return NULL; }
  buf[got / 2 - 1] = 0;
  return buf;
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
  if (size && fwrite(data, 1, size, w->f) != size) { w->ok = 0; return 0; }
  return 1;
}

static int ensure_parent(const char *path, char **err) {
  const char *slash = NULL;
  for (const char *p = path; *p; p++)
    if (*p == '/' || *p == '\\') slash = p;
  if (!slash || slash == path) return 0;
  char *dir = em_strfmt("%.*s", (int)(slash - path), path);
  if (!dir) { em_set_err(err, "Out of memory."); return -1; }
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
  if (!w.f) { em_set_err(err, "Cannot write %s: %s", path, strerror(errno)); return -1; }
  w.ok = 1;
  int saved = FPDF_SaveAsCopy(doc, &w.base, 0), closed = fclose(w.f);
  if (!saved || !w.ok || closed != 0) { em_set_err(err, "Cannot save %s.", path); return -1; }
  return 0;
}

/* ---- pdf.info ---- */

static int pdf_info(const Json *j, Sb *out) {
  char *path = NULL, *err = NULL;
  PdfDoc doc;
  memset(&doc, 0, sizeof(doc));
  if (json_get_str(j, j->root, "path", &path) != 0 || !path)
    FAIL("pdf.info needs a path.");
  if (pdf_open(path, &doc, &err) != 0) goto done;
  Sb res;
  sb_init(&res);
  int pages = FPDF_GetPageCount(doc.doc);
  sb_printf(&res, "{\"pages\":%d,\"page_sizes\":[", pages);
  int shown = pages > 100 ? 100 : pages;
  for (int i = 0, emitted = 0; i < shown; i++) {
    FPDF_PAGE page = FPDF_LoadPage(doc.doc, i);
    if (!page) continue;
    double w = FPDF_GetPageWidthF(page), h = FPDF_GetPageHeightF(page);
    FPDF_ClosePage(page);
    if (emitted++) sb_putc(&res, ',');
    sb_printf(&res, "{\"width\":%.2f,\"height\":%.2f}", w, h);
  }
  sb_puts(&res, "],\"page_sizes_truncated\":");
  sb_puts(&res, pages > shown ? "true" : "false");
  sb_puts(&res, ",\"metadata\":{");
  static const char *keys[] = {"Title", "Author", "Subject", "Keywords",
                               "Creator", "Producer", "CreationDate", "ModDate"};
  static const char *names[] = {"title", "author", "subject", "keywords", "creator",
                                "producer", "creation_date", "modification_date"};
  for (int i = 0; i < 8; i++) {
    if (i) sb_putc(&res, ',');
    sb_json_str(&res, names[i]);
    sb_putc(&res, ':');
    FPDF_WCHAR *text = meta_text(doc.doc, keys[i]);
    if (text) {
      size_t units = 0;
      while (text[units]) units++;
      sb_json_u16(&res, (const uint16_t *)text, units);
      free(text);
    } else {
      sb_puts(&res, "\"\"");
    }
  }
  sb_puts(&res, "}}");
  reply_result(out, &res);
done:
  pdf_close(&doc);
  free(path);
  if (err) reply_fail_take(out, err);
  return 0;
}

/* ---- pdf.extract_text ---- */

static int pdf_extract_text(const Json *j, Sb *out) {
  char *path = NULL, *spec = NULL, *err = NULL;
  PdfDoc doc;
  memset(&doc, 0, sizeof(doc));
  int *selected = NULL;
  Sb text;
  sb_init(&text);
  if (json_get_str(j, j->root, "path", &path) != 0 || !path)
    FAIL("pdf.extract_text needs a path.");
  json_get_str(j, j->root, "pages", &spec);
  if (pdf_open(path, &doc, &err) != 0) goto done;
  int pages = FPDF_GetPageCount(doc.doc), count = 0;
  if (parse_pages(spec, pages, &selected, &count, &err) != 0) goto done;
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
          sb_put_u16(&text, ws, (size_t)(got > 0 ? got - 1 : nchars));
          free(ws);
        }
      }
      FPDFText_ClosePage(tp);
    }
    FPDF_ClosePage(page);
    if (i + 1 < count) sb_put_utf8(&text, 0x0c);
  }
  if (em_cancelled()) { reply_fail(out, "Stopped."); goto done; }
  Sb res;
  sb_init(&res);
  sb_puts(&res, "{\"text\":");
  sb_json_strn(&res, text.p ? text.p : "", text.len);
  sb_putc(&res, '}');
  reply_result(out, &res);
done:
  free(selected);
  pdf_close(&doc);
  sb_free(&text);
  free(spec);
  free(path);
  if (err) reply_fail_take(out, err);
  return 0;
}

/* ---- pdf.render ---- */

static int pdf_render(const Json *j, Sb *out) {
  char *path = NULL, *out_dir = NULL, *spec = NULL, *format = NULL, *err = NULL;
  PdfDoc doc;
  memset(&doc, 0, sizeof(doc));
  int *selected = NULL, written = 0;
  Sb files;
  sb_init(&files);
  if (json_get_str(j, j->root, "path", &path) != 0 || !path)
    FAIL("pdf.render needs a path.");
  if (json_get_str(j, j->root, "out_dir", &out_dir) != 0 || !out_dir)
    FAIL("pdf.render needs out_dir.");
  json_get_str(j, j->root, "pages", &spec);
  json_get_str(j, j->root, "format", &format);
  int dpi = json_int(j, json_member(j, j->root, "dpi"), 150);
  if (dpi < 72) dpi = 72;
  if (dpi > 600) dpi = 600;
  const char *f = format && *format ? format : "png", *encoder = "png", *ext = "png";
  if (!strcmp(f, "jpeg") || !strcmp(f, "jpg")) { encoder = "jpeg"; ext = "jpg"; }
  else if (strcmp(f, "png") != 0) FAIL("Unsupported render format: %s (png or jpeg).", f);
  if (em_mkdirs(out_dir, &err) != 0) goto done;
  if (pdf_open(path, &doc, &err) != 0) goto done;
  int pages = FPDF_GetPageCount(doc.doc), count = 0;
  /* The schema promises page 1 when render names none. */
  if (parse_pages(spec && *spec ? spec : "1", pages, &selected, &count, &err) != 0)
    goto done;
  for (int i = 0; i < count; i++) {
    if (em_cancelled()) break;
    FPDF_PAGE page = FPDF_LoadPage(doc.doc, selected[i]);
    if (!page) continue;
    int pw = (int)ceil(FPDF_GetPageWidthF(page) * dpi / 72.0);
    int ph = (int)ceil(FPDF_GetPageHeightF(page) * dpi / 72.0);
    if (pw < 1) pw = 1;
    if (ph < 1) ph = 1;
    if (pw > 20000 || ph > 20000 || (double)pw * ph > 4.0e8) {
      FPDF_ClosePage(page);
      FAIL("Page %d at %d dpi is too large to render (%dx%d).", selected[i] + 1, dpi, pw, ph);
    }
    FPDF_BITMAP bm = FPDFBitmap_CreateEx(pw, ph, FPDFBitmap_BGRA, NULL, 0);
    if (!bm) {
      FPDF_ClosePage(page);
      FAIL("Cannot allocate a %dx%d bitmap.", pw, ph);
    }
    FPDFBitmap_FillRect(bm, 0, 0, pw, ph, 0xFFFFFFFF);
    FPDF_RenderPageBitmap(bm, page, 0, 0, pw, ph, 0, FPDF_ANNOT);
    FPDF_ClosePage(page);
    uint8_t *src = (uint8_t *)FPDFBitmap_GetBuffer(bm);
    int stride = FPDFBitmap_GetStride(bm);
    uint8_t *rgba = (uint8_t *)malloc((size_t)pw * (size_t)ph * 4);
    if (!rgba) { FPDFBitmap_Destroy(bm); FAIL("Out of memory."); }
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
    if (!file) { free(rgba); FAIL("Out of memory."); }
    int failed = em_encode_image(file, encoder, 90, rgba, pw, ph, &err);
    free(rgba);
    if (failed != 0) { free(file); goto done; }
    if (written) sb_putc(&files, ',');
    sb_json_str(&files, file);
    written++;
    free(file);
  }
  if (em_cancelled()) { reply_fail(out, "Stopped."); goto done; }
  Sb res;
  sb_init(&res);
  sb_printf(&res, "{\"files\":[%s],\"pages\":%d}", files.p ? files.p : "", written);
  reply_result(out, &res);
done:
  free(selected);
  pdf_close(&doc);
  sb_free(&files);
  free(path);
  free(out_dir);
  free(spec);
  free(format);
  if (err) reply_fail_take(out, err);
  return 0;
}

/* ---- pdf.merge ---- */

static int pdf_merge(const Json *j, Sb *out) {
  int inputs_tok = json_member(j, j->root, "inputs");
  int ninputs = json_array_len(j, inputs_tok);
  char *output = NULL, *err = NULL;
  FPDF_DOCUMENT merged = NULL;
  if (ninputs < 2 || json_get_str(j, j->root, "output", &output) != 0 || !output)
    FAIL("pdf.merge needs inputs (two or more PDFs) and output.");
  merged = FPDF_CreateNewDocument();
  if (!merged) FAIL("Cannot create a PDF document.");
  int index = 0;
  for (int i = 0; i < ninputs; i++) {
    if (em_cancelled()) { reply_fail(out, "Stopped."); goto done; }
    int tok = json_array_at(j, inputs_tok, i);
    char *input = NULL;
    if (json_string_dup(j, tok, &input) != 0 || !input) continue;
    PdfDoc src;
    memset(&src, 0, sizeof(src));
    int opened = pdf_open(input, &src, &err);
    if (opened == 0) {
      int pages = FPDF_GetPageCount(src.doc);
      if (!FPDF_ImportPages(merged, src.doc, NULL, index))
        err = em_strfmt("Cannot import pages from %s.", input);
      index += pages;
      pdf_close(&src);
    }
    free(input);
    if (opened != 0 || err) goto done;
  }
  if (em_cancelled()) { reply_fail(out, "Stopped."); goto done; }
  if (pdf_save(merged, output, &err) != 0) goto done;
  Sb res;
  sb_init(&res);
  sb_puts(&res, "{\"output\":");
  sb_json_str(&res, output);
  sb_printf(&res, ",\"pages\":%d}", index);
  reply_result(out, &res);
done:
  if (merged) FPDF_CloseDocument(merged);
  free(output);
  if (err) reply_fail_take(out, err);
  return 0;
}

/* ---- dispatch ---- */

int op_pdf(const char *action, const Json *j, Sb *out) {
  pdf_init();
  if (!strcmp(action, "info")) return pdf_info(j, out);
  if (!strcmp(action, "extract_text")) return pdf_extract_text(j, out);
  if (!strcmp(action, "render")) return pdf_render(j, out);
  if (!strcmp(action, "merge")) return pdf_merge(j, out);
  reply_fail(out, "Unknown pdf action: %s", action);
  return 0;
}
