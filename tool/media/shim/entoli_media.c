#include "entoli_media.h"
#include "shim.h"

#include <stdarg.h>
#include <stdlib.h>
#include <string.h>

/* ---- cancel flag ---- */

#if defined(__GNUC__) || defined(__clang__)
#define EM_STORE(p, v) __atomic_store_n((p), (v), __ATOMIC_SEQ_CST)
#define EM_LOAD(p) __atomic_load_n((p), __ATOMIC_SEQ_CST)
#else
#define EM_STORE(p, v) (*(p) = (v))
#define EM_LOAD(p) (*(p))
#endif

static volatile int g_cancel = 0;

void entoli_media_cancel(void) { EM_STORE(&g_cancel, 1); }

void entoli_media_reset_cancel(void) { EM_STORE(&g_cancel, 0); }

int em_cancelled(void) { return EM_LOAD(&g_cancel); }

/* ---- string builder ---- */

void sb_init(Sb *b) {
  b->p = NULL;
  b->len = 0;
  b->cap = 0;
  b->fail = 0;
}

void sb_free(Sb *b) {
  free(b->p);
  b->p = NULL;
  b->len = 0;
  b->cap = 0;
}

static int sb_reserve(Sb *b, size_t extra) {
  if (b->fail) return 0;
  size_t need = b->len + extra + 1;
  if (need <= b->cap) return 1;
  size_t cap = b->cap ? b->cap : 256;
  while (cap < need) cap *= 2;
  char *p = (char *)realloc(b->p, cap);
  if (!p) {
    b->fail = 1;
    return 0;
  }
  b->p = p;
  b->cap = cap;
  return 1;
}

void sb_putn(Sb *b, const char *s, size_t n) {
  if (!sb_reserve(b, n)) return;
  memcpy(b->p + b->len, s, n);
  b->len += n;
  b->p[b->len] = '\0';
}

void sb_putc(Sb *b, char c) { sb_putn(b, &c, 1); }

void sb_puts(Sb *b, const char *s) {
  if (!s) return;
  sb_putn(b, s, strlen(s));
}

void sb_printf(Sb *b, const char *fmt, ...) {
  if (b->fail) return;
  va_list ap;
  va_start(ap, fmt);
  va_list ap2;
  va_copy(ap2, ap);
  int n = vsnprintf(NULL, 0, fmt, ap);
  va_end(ap);
  if (n < 0) {
    va_end(ap2);
    return;
  }
  if (!sb_reserve(b, (size_t)n)) {
    va_end(ap2);
    return;
  }
  vsnprintf(b->p + b->len, (size_t)n + 1, fmt, ap2);
  va_end(ap2);
  b->len += (size_t)n;
}

void sb_take(Sb *b, char *p) {
  if (!p) return;
  sb_puts(b, p);
  free(p);
}

void sb_json_strn(Sb *b, const char *s, size_t n) {
  if (!sb_reserve(b, n + 2)) return;
  sb_putc(b, '"');
  for (size_t i = 0; i < n; i++) {
    unsigned char c = (unsigned char)s[i];
    switch (c) {
      case '"': sb_puts(b, "\\\""); break;
      case '\\': sb_puts(b, "\\\\"); break;
      case '\b': sb_puts(b, "\\b"); break;
      case '\f': sb_puts(b, "\\f"); break;
      case '\n': sb_puts(b, "\\n"); break;
      case '\r': sb_puts(b, "\\r"); break;
      case '\t': sb_puts(b, "\\t"); break;
      default:
        if (c < 0x20) {
          sb_printf(b, "\\u%04x", c);
        } else {
          sb_putc(b, (char)c);
        }
    }
  }
  sb_putc(b, '"');
}

void sb_json_str(Sb *b, const char *s) {
  sb_json_strn(b, s ? s : "", s ? strlen(s) : 0);
}

static void utf8_put(Sb *b, unsigned cp) {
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

void sb_json_u16(Sb *b, const uint16_t *ws, size_t count) {
  Sb tmp;
  sb_init(&tmp);
  for (size_t i = 0; i < count; i++) {
    uint32_t cp = ws[i];
    if (cp == 0) break;
    if (cp >= 0xd800 && cp <= 0xdbff && i + 1 < count) {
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
    utf8_put(&tmp, cp);
  }
  sb_json_strn(b, tmp.p ? tmp.p : "", tmp.len);
  sb_free(&tmp);
}

/* ---- JSON request ---- */

int json_parse(Json *j, const char *text) {
  memset(j, 0, sizeof(*j));
  j->text = text;
  size_t len = strlen(text);
  jsmn_parser p;
  jsmn_init(&p);
  int n = jsmn_parse(&p, text, len, NULL, 0);
  if (n <= 0) return -1;
  j->toks = (jsmntok_t *)calloc((size_t)n, sizeof(jsmntok_t));
  if (!j->toks) return -2;
  jsmn_init(&p);
  int r = jsmn_parse(&p, text, len, j->toks, (unsigned)n);
  if (r < 0) {
    free(j->toks);
    j->toks = NULL;
    return -1;
  }
  j->n = r;
  j->root = 0;
  return 0;
}

void json_free(Json *j) {
  free(j->toks);
  j->toks = NULL;
  j->n = 0;
}

/* The next token after the subtree rooted at `i`: every descendant lies
 * between the token's own start and end offsets, since the parse is preorder. */
static int tok_skip(const Json *j, int i) {
  if (i < 0 || i >= j->n) return j->n;
  int end = j->toks[i].end;
  int next = i + 1;
  while (next < j->n && j->toks[next].start < end) next++;
  return next;
}

static int tok_is(const Json *j, int i, const char *word) {
  if (i < 0 || i >= j->n) return 0;
  const jsmntok_t *t = &j->toks[i];
  size_t len = (size_t)(t->end - t->start);
  return len == strlen(word) &&
         strncmp(j->text + t->start, word, len) == 0;
}

int json_is_null(const Json *j, int tok) {
  return tok >= 0 && tok < j->n && tok_is(j, tok, "null");
}

int json_member(const Json *j, int obj, const char *key) {
  if (obj < 0 || obj >= j->n || j->toks[obj].type != JSMN_OBJECT) return -1;
  size_t klen = strlen(key);
  int end = j->toks[obj].end;
  int next = obj + 1;
  while (next < j->n && j->toks[next].start < end) {
    int k = next;
    int v = next + 1;
    if (v >= j->n || j->toks[v].start >= end) break;
    const jsmntok_t *kt = &j->toks[k];
    if (kt->type == JSMN_STRING &&
        (size_t)(kt->end - kt->start) == klen &&
        strncmp(j->text + kt->start, key, klen) == 0) {
      return v;
    }
    next = tok_skip(j, v);
  }
  return -1;
}

int json_array_len(const Json *j, int arr) {
  if (arr < 0 || arr >= j->n || j->toks[arr].type != JSMN_ARRAY) return 0;
  int end = j->toks[arr].end;
  int next = arr + 1;
  int count = 0;
  while (next < j->n && j->toks[next].start < end) {
    count++;
    next = tok_skip(j, next);
  }
  return count;
}

int json_array_at(const Json *j, int arr, int index) {
  if (arr < 0 || arr >= j->n || j->toks[arr].type != JSMN_ARRAY) return -1;
  int end = j->toks[arr].end;
  int next = arr + 1;
  int i = 0;
  while (next < j->n && j->toks[next].start < end) {
    if (i == index) return next;
    next = tok_skip(j, next);
    i++;
  }
  return -1;
}

/* Decode a JSON string token into UTF-8. */
int json_string_dup(const Json *j, int tok, char **out) {
  if (out) *out = NULL;
  if (tok < 0 || tok >= j->n || j->toks[tok].type != JSMN_STRING) return -1;
  const char *s = j->text + j->toks[tok].start;
  size_t len = (size_t)(j->toks[tok].end - j->toks[tok].start);
  char *buf = (char *)malloc(len + 1);
  if (!buf) return -2;
  size_t o = 0;
  for (size_t i = 0; i < len; i++) {
    unsigned char c = (unsigned char)s[i];
    if (c != '\\' || i + 1 >= len) {
      buf[o++] = (char)c;
      continue;
    }
    unsigned char e = (unsigned char)s[++i];
    switch (e) {
      case '"': buf[o++] = '"'; break;
      case '\\': buf[o++] = '\\'; break;
      case '/': buf[o++] = '/'; break;
      case 'b': buf[o++] = '\b'; break;
      case 'f': buf[o++] = '\f'; break;
      case 'n': buf[o++] = '\n'; break;
      case 'r': buf[o++] = '\r'; break;
      case 't': buf[o++] = '\t'; break;
      case 'u': {
        if (i + 4 >= len) {
          free(buf);
          return -1;
        }
        unsigned cp = 0;
        for (int k = 1; k <= 4; k++) {
          unsigned char h = (unsigned char)s[i + k];
          unsigned d;
          if (h >= '0' && h <= '9') d = h - '0';
          else if (h >= 'a' && h <= 'f') d = h - 'a' + 10;
          else if (h >= 'A' && h <= 'F') d = h - 'A' + 10;
          else {
            free(buf);
            return -1;
          }
          cp = (cp << 4) | d;
        }
        i += 4;
        if (cp >= 0xd800 && cp <= 0xdbff && i + 6 < len && s[i + 1] == '\\' &&
            s[i + 2] == 'u') {
          unsigned lo = 0;
          int ok = 1;
          for (int k = 3; k <= 6; k++) {
            unsigned char h = (unsigned char)s[i + k];
            unsigned d;
            if (h >= '0' && h <= '9') d = h - '0';
            else if (h >= 'a' && h <= 'f') d = h - 'a' + 10;
            else if (h >= 'A' && h <= 'F') d = h - 'A' + 10;
            else { ok = 0; break; }
            lo = (lo << 4) | d;
          }
          if (ok && lo >= 0xdc00 && lo <= 0xdfff) {
            cp = 0x10000 + ((cp - 0xd800) << 10) + (lo - 0xdc00);
            i += 6;
          }
        }
        Sb tmp;
        sb_init(&tmp);
        utf8_put(&tmp, cp);
        if (tmp.p) {
          memcpy(buf + o, tmp.p, tmp.len);
          o += tmp.len;
        }
        sb_free(&tmp);
        break;
      }
      default:
        buf[o++] = (char)e;
        break;
    }
  }
  buf[o] = '\0';
  if (out) {
    *out = buf;
  } else {
    free(buf);
  }
  return 0;
}

static int64_t tok_number(const Json *j, int tok, int64_t fallback) {
  if (tok < 0 || tok >= j->n) return fallback;
  char tmp[64];
  size_t len = (size_t)(j->toks[tok].end - j->toks[tok].start);
  if (len == 0 || len >= sizeof(tmp)) return fallback;
  memcpy(tmp, j->text + j->toks[tok].start, len);
  tmp[len] = '\0';
  char *end = NULL;
  errno = 0;
  long long v = strtoll(tmp, &end, 10);
  if (errno != 0 || end == tmp) return fallback;
  return (int64_t)v;
}

int json_int(const Json *j, int tok, int fallback) {
  int64_t v = tok_number(j, tok, (int64_t)fallback);
  if (v < INT32_MIN || v > INT32_MAX) return fallback;
  return (int)v;
}

int64_t json_int64(const Json *j, int tok, int64_t fallback) {
  return tok_number(j, tok, fallback);
}

double json_double(const Json *j, int tok, double fallback) {
  if (tok < 0 || tok >= j->n) return fallback;
  char tmp[64];
  size_t len = (size_t)(j->toks[tok].end - j->toks[tok].start);
  if (len == 0 || len >= sizeof(tmp)) return fallback;
  memcpy(tmp, j->text + j->toks[tok].start, len);
  tmp[len] = '\0';
  char *end = NULL;
  double v = strtod(tmp, &end);
  if (end == tmp) return fallback;
  return v;
}

int json_bool(const Json *j, int tok, int fallback) {
  if (tok < 0 || tok >= j->n) return fallback;
  if (tok_is(j, tok, "true")) return 1;
  if (tok_is(j, tok, "false")) return 0;
  return fallback;
}

int json_object_len(const Json *j, int obj) {
  if (obj < 0 || obj >= j->n || j->toks[obj].type != JSMN_OBJECT) return 0;
  int end = j->toks[obj].end;
  int next = obj + 1;
  int count = 0;
  while (next < j->n && j->toks[next].start < end) {
    int v = next + 1;
    if (v >= j->n || j->toks[v].start >= end) break;
    count++;
    next = tok_skip(j, v);
  }
  return count;
}

int json_object_at(const Json *j, int obj, int index, const char **key,
                   int *key_len, int *value) {
  if (obj < 0 || obj >= j->n || j->toks[obj].type != JSMN_OBJECT) return -1;
  int end = j->toks[obj].end;
  int next = obj + 1;
  int i = 0;
  while (next < j->n && j->toks[next].start < end) {
    int k = next;
    int v = next + 1;
    if (v >= j->n || j->toks[v].start >= end) break;
    if (i == index) {
      if (key) *key = j->text + j->toks[k].start;
      if (key_len) *key_len = j->toks[k].end - j->toks[k].start;
      if (value) *value = v;
      return 0;
    }
    next = tok_skip(j, v);
    i++;
  }
  return -1;
}

int json_scalar_dup(const Json *j, int tok, char **out) {
  if (out) *out = NULL;
  if (tok < 0 || tok >= j->n) return -1;
  if (j->toks[tok].type == JSMN_STRING) return json_string_dup(j, tok, out);
  if (j->toks[tok].type != JSMN_PRIMITIVE) return -1;
  size_t len = (size_t)(j->toks[tok].end - j->toks[tok].start);
  char *buf = (char *)malloc(len + 1);
  if (!buf) return -2;
  memcpy(buf, j->text + j->toks[tok].start, len);
  buf[len] = '\0';
  if (out) *out = buf;
  else free(buf);
  return 0;
}

int json_key_dup(const Json *j, int obj, int index, char **key, int *value) {
  if (key) *key = NULL;
  if (obj < 0 || obj >= j->n || j->toks[obj].type != JSMN_OBJECT) return -1;
  int end = j->toks[obj].end;
  int next = obj + 1;
  int i = 0;
  while (next < j->n && j->toks[next].start < end) {
    int k = next;
    int v = next + 1;
    if (v >= j->n || j->toks[v].start >= end) break;
    if (i == index) {
      if (value) *value = v;
      return json_string_dup(j, k, key);
    }
    next = tok_skip(j, v);
    i++;
  }
  return -1;
}

int json_get(const Json *j, int obj, const char *key) {
  return json_member(j, obj, key);
}

int json_get_str(const Json *j, int obj, const char *key, char **out) {
  int t = json_member(j, obj, key);
  if (t < 0) return -1;
  return json_string_dup(j, t, out);
}

/* ---- replies ---- */

void reply_ok_begin(Sb *out) {
  out->len = 0;
  out->fail = 0;
  sb_puts(out, "{\"ok\":true,\"result\":");
}

void reply_ok_end(Sb *out) { sb_putc(out, '}'); }

static void reply_error_text(Sb *out, const char *msg) {
  out->len = 0;
  out->fail = 0;
  sb_puts(out, "{\"ok\":false,\"error\":");
  sb_json_str(out, msg);
  sb_putc(out, '}');
}

void reply_fail(Sb *out, const char *fmt, ...) {
  char buf[1024];
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(buf, sizeof(buf), fmt, ap);
  va_end(ap);
  reply_error_text(out, buf);
}

void reply_fail_take(Sb *out, char *err) {
  reply_error_text(out, err ? err : "Failed.");
  free(err);
}

void reply_cancel(Sb *out) {
  out->len = 0;
  out->fail = 0;
  sb_puts(out, "{\"ok\":false,\"error\":\"Stopped.\",\"cancelled\":true}");
}

/* ---- helpers ---- */

char *em_strdup(const char *s) {
  if (!s) return NULL;
  size_t n = strlen(s) + 1;
  char *p = (char *)malloc(n);
  if (p) memcpy(p, s, n);
  return p;
}

char *em_strfmt(const char *fmt, ...) {
  va_list ap;
  va_start(ap, fmt);
  va_list ap2;
  va_copy(ap2, ap);
  int n = vsnprintf(NULL, 0, fmt, ap);
  va_end(ap);
  if (n < 0) {
    va_end(ap2);
    return NULL;
  }
  char *p = (char *)malloc((size_t)n + 1);
  if (p) vsnprintf(p, (size_t)n + 1, fmt, ap2);
  va_end(ap2);
  return p;
}

void em_set_err(char **err, const char *fmt, ...) {
  if (!err || *err) return;
  va_list ap;
  va_start(ap, fmt);
  va_list ap2;
  va_copy(ap2, ap);
  int n = vsnprintf(NULL, 0, fmt, ap);
  va_end(ap);
  if (n >= 0) {
    char *p = (char *)malloc((size_t)n + 1);
    if (p) {
      vsnprintf(p, (size_t)n + 1, fmt, ap2);
      *err = p;
    }
  }
  va_end(ap2);
}

const char *em_basename(const char *path) {
  if (!path) return "";
  const char *b = path;
  for (const char *p = path; *p; p++) {
    if (*p == '/' || *p == '\\') b = p + 1;
  }
  return b;
}

const char *em_extension(const char *path) {
  const char *b = em_basename(path);
  const char *dot = strrchr(b, '.');
  return dot && dot != b ? dot + 1 : "";
}

int em_ends_with_ci(const char *s, const char *suffix) {
  if (!s || !suffix) return 0;
  size_t n = strlen(s), m = strlen(suffix);
  if (m > n) return 0;
  for (size_t i = 0; i < m; i++) {
    if (tolower((unsigned char)s[n - m + i]) !=
        tolower((unsigned char)suffix[i])) {
      return 0;
    }
  }
  return 1;
}

int em_ci_eq(const char *a, const char *b) {
  return a && b && strlen(a) == strlen(b) && em_ends_with_ci(a, b);
}

int em_read_file(const char *path, uint8_t **data, size_t *size, char **err) {
  *data = NULL;
  *size = 0;
  FILE *f = fopen(path, "rb");
  if (!f) {
    em_set_err(err, "Cannot open %s: %s", path, strerror(errno));
    return -1;
  }
  if (fseek(f, 0, SEEK_END) != 0) {
    fclose(f);
    em_set_err(err, "Cannot read %s.", path);
    return -1;
  }
  long len = ftell(f);
  if (len < 0) {
    fclose(f);
    em_set_err(err, "Cannot read %s.", path);
    return -1;
  }
  rewind(f);
  uint8_t *buf = (uint8_t *)malloc((size_t)len + 1);
  if (!buf) {
    fclose(f);
    em_set_err(err, "Out of memory reading %s.", path);
    return -1;
  }
  size_t got = fread(buf, 1, (size_t)len, f);
  fclose(f);
  if (got != (size_t)len) {
    free(buf);
    em_set_err(err, "Cannot read %s.", path);
    return -1;
  }
  buf[len] = 0;
  *data = buf;
  *size = (size_t)len;
  return 0;
}

int em_write_file(const char *path, const void *data, size_t size, char **err) {
  FILE *f = fopen(path, "wb");
  if (!f) {
    em_set_err(err, "Cannot write %s: %s", path, strerror(errno));
    return -1;
  }
  size_t put = size ? fwrite(data, 1, size, f) : 0;
  if (fclose(f) != 0 || put != size) {
    em_set_err(err, "Cannot write %s.", path);
    return -1;
  }
  return 0;
}

char *em_join_path(const char *dir, const char *name) {
  if (!dir || !dir[0]) return em_strdup(name);
  size_t dl = strlen(dir);
  int slash = dir[dl - 1] == '/' || dir[dl - 1] == '\\';
  return em_strfmt("%s%s%s", dir, slash ? "" : (EM_PATH_SEP == '\\' ? "\\" : "/"),
                   name);
}

int em_mkdirs(const char *path, char **err) {
  if (!path || !path[0]) return 0;
  char *copy = em_strdup(path);
  if (!copy) {
    em_set_err(err, "Out of memory.");
    return -1;
  }
  size_t len = strlen(copy);
  /* Skip a Windows drive prefix. */
  size_t i = 0;
#if defined(_WIN32)
  if (len >= 2 && copy[1] == ':') i = 2;
#endif
  for (; i <= len; i++) {
    if (copy[i] == '/' || copy[i] == '\\' || copy[i] == '\0') {
      char saved = copy[i];
      copy[i] = '\0';
      if (i > 0 && copy[i - 1] != ':' && copy[i - 1] != '\0') {
        if (em_mkdir_one(copy) != 0 && errno != EEXIST) {
          int e = errno;
          free(copy);
          em_set_err(err, "Cannot create %s: %s", path, strerror(e));
          return -1;
        }
      }
      copy[i] = saved;
    }
  }
  free(copy);
  return 0;
}

/* ---- dispatch ---- */

ENTOLI_MEDIA_API void entoli_media_free(char *response) { free(response); }

ENTOLI_MEDIA_API int entoli_media_call(const char *op,
                                       const char *request_json,
                                       char **response_json) {
  entoli_media_reset_cancel();
  if (response_json) *response_json = NULL;
  Sb out;
  sb_init(&out);

  if (!op || !request_json || !response_json) {
    reply_fail(&out, "Missing operation or request.");
    goto done;
  }

  Json j;
  int parsed = json_parse(&j, request_json);
  if (parsed != 0) {
    reply_fail(&out, "The request is not valid JSON.");
    goto done;
  }

  const char *dot = strchr(op, '.');
  if (!dot || dot == op || !dot[1]) {
    reply_fail(&out, "Unknown operation: %s", op);
    json_free(&j);
    goto done;
  }
  size_t plen = (size_t)(dot - op);
  const char *action = dot + 1;
  if (plen == 3 && strncmp(op, "pdf", 3) == 0) {
    op_pdf(action, &j, &out);
  } else if (plen == 5 && strncmp(op, "media", 5) == 0) {
    op_media(action, &j, &out);
  } else if (plen == 5 && strncmp(op, "image", 5) == 0) {
    op_image(action, &j, &out);
  } else {
    reply_fail(&out, "Unknown operation: %s", op);
  }
  json_free(&j);

done:
  if (out.fail || !out.p) {
    free(out.p);
    out.p = (char *)malloc(48);
    if (!out.p) return -1;
    strcpy(out.p, "{\"ok\":false,\"error\":\"Out of memory.\"}");
    out.len = strlen(out.p);
  }
  *response_json = out.p;
  return 0;
}
