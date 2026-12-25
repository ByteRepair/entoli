#include "entoli_media.h"
#include "shim.h"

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
int em_cancelled(void) { return EM_LOAD(&g_cancel); }

/* ---- formatting ---- */
static char *em_vfmt(const char *fmt, va_list ap) {
  va_list ap2;
  va_copy(ap2, ap);
  int n = vsnprintf(NULL, 0, fmt, ap);
  if (n < 0) { va_end(ap2); return NULL; }
  char *p = (char *)malloc((size_t)n + 1);
  if (p) vsnprintf(p, (size_t)n + 1, fmt, ap2);
  va_end(ap2);
  return p;
}
char *em_strdup(const char *s) {
  if (!s) return NULL;
  char *p = (char *)malloc(strlen(s) + 1);
  if (p) strcpy(p, s);
  return p;
}
char *em_strfmt(const char *fmt, ...) {
  va_list ap;
  va_start(ap, fmt);
  char *p = em_vfmt(fmt, ap);
  va_end(ap);
  return p;
}
void em_set_err(char **err, const char *fmt, ...) {
  if (!err || *err) return;
  va_list ap;
  va_start(ap, fmt);
  *err = em_vfmt(fmt, ap);
  va_end(ap);
}

/* ---- string builder ---- */
void sb_init(Sb *b) { b->p = NULL; b->len = 0; b->cap = 0; b->fail = 0; }
void sb_free(Sb *b) { free(b->p); b->p = NULL; b->len = 0; b->cap = 0; }
static int sb_reserve(Sb *b, size_t extra) {
  if (b->fail) return 0;
  size_t need = b->len + extra + 1;
  if (need <= b->cap) return 1;
  size_t cap = b->cap ? b->cap : 256;
  while (cap < need) cap *= 2;
  char *p = (char *)realloc(b->p, cap);
  if (!p) { b->fail = 1; return 0; }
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
void sb_puts(Sb *b, const char *s) { if (s) sb_putn(b, s, strlen(s)); }
void sb_printf(Sb *b, const char *fmt, ...) {
  if (b->fail) return;
  va_list ap;
  va_start(ap, fmt);
  char *s = em_vfmt(fmt, ap);
  va_end(ap);
  if (s) { sb_puts(b, s); free(s); } else b->fail = 1;
}
void sb_json_strn(Sb *b, const char *s, size_t n) {
  if (!sb_reserve(b, n + 2)) return;
  sb_putc(b, '"');
  for (size_t i = 0; i < n; i++) {
    unsigned char c = (unsigned char)s[i];
    const char *esc = c == '"' ? "\\\"" : c == '\\' ? "\\\\" : c == '\b' ? "\\b"
                      : c == '\f' ? "\\f" : c == '\n' ? "\\n" : c == '\r' ? "\\r"
                      : c == '\t' ? "\\t" : NULL;
    if (esc) sb_puts(b, esc);
    else if (c < 0x20) sb_printf(b, "\\u%04x", c);
    else sb_putc(b, (char)c);
  }
  sb_putc(b, '"');
}
void sb_json_str(Sb *b, const char *s) {
  sb_json_strn(b, s ? s : "", s ? strlen(s) : 0);
}
void sb_put_utf8(Sb *b, uint32_t cp) {
  if (cp < 0x80) { sb_putc(b, (char)cp); return; }
  int n = cp < 0x800 ? 2 : cp < 0x10000 ? 3 : 4;
  if (n == 2) sb_putc(b, (char)(0xc0 | (cp >> 6)));
  else if (n == 3) sb_putc(b, (char)(0xe0 | (cp >> 12)));
  else sb_putc(b, (char)(0xf0 | (cp >> 18)));
  for (int i = n - 1; i > 0; i--)
    sb_putc(b, (char)(0x80 | ((cp >> (6 * (i - 1))) & 0x3f)));
}
void sb_put_u16(Sb *b, const uint16_t *ws, size_t count) {
  for (size_t i = 0; i < count; i++) {
    uint32_t cp = ws[i];
    if (cp == 0) continue;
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
    sb_put_utf8(b, cp);
  }
}
void sb_json_u16(Sb *b, const uint16_t *ws, size_t count) {
  Sb tmp;
  sb_init(&tmp);
  sb_put_u16(&tmp, ws, count);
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
  if (r < 0) { free(j->toks); j->toks = NULL; return -1; }
  j->n = r;
  j->root = 0;
  return 0;
}
void json_free(Json *j) { free(j->toks); j->toks = NULL; j->n = 0; }

/* The next token after the subtree rooted at `i`: every descendant lies
 * between the token's own start and end offsets, since the parse is preorder. */
static int tok_skip(const Json *j, int i) {
  if (i < 0 || i >= j->n) return j->n;
  int end = j->toks[i].end, next = i + 1;
  while (next < j->n && j->toks[next].start < end) next++;
  return next;
}
int json_member(const Json *j, int obj, const char *key) {
  if (obj < 0 || obj >= j->n || j->toks[obj].type != JSMN_OBJECT) return -1;
  size_t klen = strlen(key);
  int end = j->toks[obj].end;
  for (int next = obj + 1; next < j->n && j->toks[next].start < end;) {
    int v = next + 1;
    if (v >= j->n || j->toks[v].start >= end) break;
    const jsmntok_t *kt = &j->toks[next];
    if (kt->type == JSMN_STRING && (size_t)(kt->end - kt->start) == klen &&
        strncmp(j->text + kt->start, key, klen) == 0)
      return v;
    next = tok_skip(j, v);
  }
  return -1;
}
int json_array_len(const Json *j, int arr) {
  if (arr < 0 || arr >= j->n || j->toks[arr].type != JSMN_ARRAY) return 0;
  int end = j->toks[arr].end, count = 0;
  for (int next = arr + 1; next < j->n && j->toks[next].start < end;) {
    count++;
    next = tok_skip(j, next);
  }
  return count;
}
int json_array_at(const Json *j, int arr, int index) {
  if (arr < 0 || arr >= j->n || j->toks[arr].type != JSMN_ARRAY) return -1;
  int end = j->toks[arr].end;
  for (int next = arr + 1, i = 0; next < j->n && j->toks[next].start < end;
       i++, next = tok_skip(j, next)) {
    if (i == index) return next;
  }
  return -1;
}
/* A four-digit hex escape at `at` in s[0..len). */
static int hex4(const char *s, size_t len, size_t at, unsigned *out) {
  if (at + 3 >= len) return -1;
  unsigned cp = 0;
  for (size_t k = 0; k < 4; k++) {
    unsigned char h = (unsigned char)s[at + k];
    unsigned d;
    if (h >= '0' && h <= '9') d = (unsigned)(h - '0');
    else if (h >= 'a' && h <= 'f') d = (unsigned)(h - 'a' + 10);
    else if (h >= 'A' && h <= 'F') d = (unsigned)(h - 'A' + 10);
    else return -1;
    cp = (cp << 4) | d;
  }
  *out = cp;
  return 0;
}
/* Decode a JSON string token into UTF-8. */
int json_string_dup(const Json *j, int tok, char **out) {
  if (out) *out = NULL;
  if (tok < 0 || tok >= j->n || j->toks[tok].type != JSMN_STRING) return -1;
  const char *s = j->text + j->toks[tok].start;
  size_t len = (size_t)(j->toks[tok].end - j->toks[tok].start);
  Sb b;
  sb_init(&b);
  for (size_t i = 0; i < len; i++) {
    unsigned char c = (unsigned char)s[i];
    if (c != '\\' || i + 1 >= len) { sb_putc(&b, (char)c); continue; }
    unsigned char e = (unsigned char)s[++i];
    if (e == 'u') {
      unsigned cp = 0, lo = 0;
      if (hex4(s, len, i + 1, &cp) != 0) { sb_free(&b); return -1; }
      i += 4;
      if (cp >= 0xd800 && cp <= 0xdbff && i + 6 < len && s[i + 1] == '\\' &&
          s[i + 2] == 'u' && hex4(s, len, i + 3, &lo) == 0 && lo >= 0xdc00 &&
          lo <= 0xdfff) {
        cp = 0x10000 + ((cp - 0xd800) << 10) + (lo - 0xdc00);
        i += 6;
      }
      /* An unpaired surrogate is not a code point: U+FFFD keeps the reply
       * valid UTF-8 for the Dart side. */
      if (cp >= 0xd800 && cp <= 0xdfff) cp = 0xfffd;
      sb_put_utf8(&b, cp);
      continue;
    }
    const char *esc = e == '"' ? "\"" : e == '\\' ? "\\" : e == '/' ? "/"
                      : e == 'b' ? "\b" : e == 'f' ? "\f" : e == 'n' ? "\n"
                      : e == 'r' ? "\r" : e == 't' ? "\t" : NULL;
    sb_putc(&b, esc ? esc[0] : (char)e);
  }
  if (b.fail) { sb_free(&b); return -2; }
  if (out) *out = b.p ? b.p : em_strdup("");
  else sb_free(&b);
  return 0;
}
/* The token's text in a NUL-terminated buffer. */
static int tok_text(const Json *j, int tok, char *buf, size_t cap) {
  if (tok < 0 || tok >= j->n) return -1;
  size_t len = (size_t)(j->toks[tok].end - j->toks[tok].start);
  if (len == 0 || len >= cap) return -1;
  memcpy(buf, j->text + j->toks[tok].start, len);
  buf[len] = '\0';
  return 0;
}
static int64_t tok_number(const Json *j, int tok, int64_t fallback) {
  char tmp[64], *end = NULL;
  if (tok < 0 || tok >= j->n || j->toks[tok].type != JSMN_PRIMITIVE) return fallback;
  if (tok_text(j, tok, tmp, sizeof(tmp)) != 0) return fallback;
  errno = 0;
  long long v = strtoll(tmp, &end, 10);
  return errno != 0 || end == tmp || *end != '\0' ? fallback : (int64_t)v;
}
int json_int(const Json *j, int tok, int fallback) {
  int64_t v = tok_number(j, tok, (int64_t)fallback);
  return v < INT32_MIN || v > INT32_MAX ? fallback : (int)v;
}
double json_double(const Json *j, int tok, double fallback) {
  char tmp[64], *end = NULL;
  if (tok < 0 || tok >= j->n || j->toks[tok].type != JSMN_PRIMITIVE) return fallback;
  if (tok_text(j, tok, tmp, sizeof(tmp)) != 0) return fallback;
  double v = strtod(tmp, &end);
  return end == tmp || *end != '\0' || !isfinite(v) ? fallback : v;
}
int json_bool(const Json *j, int tok, int fallback) {
  if (tok < 0 || tok >= j->n || j->toks[tok].type != JSMN_PRIMITIVE) return fallback;
  size_t len = (size_t)(j->toks[tok].end - j->toks[tok].start);
  const char *s = j->text + j->toks[tok].start;
  if (len == 4 && strncmp(s, "true", 4) == 0) return 1;
  if (len == 5 && strncmp(s, "false", 5) == 0) return 0;
  return fallback;
}
int json_get_str(const Json *j, int obj, const char *key, char **out) {
  int t = json_member(j, obj, key);
  return t < 0 ? -1 : json_string_dup(j, t, out);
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
  va_list ap;
  va_start(ap, fmt);
  char *msg = em_vfmt(fmt, ap);
  va_end(ap);
  reply_error_text(out, msg ? msg : "Failed.");
  free(msg);
}
void reply_fail_take(Sb *out, char *err) {
  reply_error_text(out, err ? err : "Failed.");
  free(err);
}
void reply_result(Sb *out, Sb *res) {
  if (res->fail) {
    reply_fail(out, "Out of memory.");
  } else {
    reply_ok_begin(out);
    if (res->p) sb_putn(out, res->p, res->len);
    reply_ok_end(out);
  }
  sb_free(res);
}

/* ---- helpers ---- */
const char *em_basename(const char *path) {
  if (!path) return "";
  const char *b = path;
  for (const char *p = path; *p; p++)
    if (*p == '/' || *p == '\\') b = p + 1;
  return b;
}
const char *em_extension(const char *path) {
  const char *b = em_basename(path), *dot = strrchr(b, '.');
  return dot && dot != b ? dot + 1 : "";
}
int em_ci_eq(const char *a, const char *b) {
  if (!a || !b) return 0;
  size_t n = strlen(a);
  if (n != strlen(b)) return 0;
  for (size_t i = 0; i < n; i++)
    if (tolower((unsigned char)a[i]) != tolower((unsigned char)b[i])) return 0;
  return 1;
}
int em_read_file(const char *path, uint8_t **data, size_t *size, char **err) {
  *data = NULL;
  *size = 0;
  FILE *f = fopen(path, "rb");
  if (!f) { em_set_err(err, "Cannot open %s: %s", path, strerror(errno)); return -1; }
  long len = -1;
  if (fseek(f, 0, SEEK_END) == 0) len = ftell(f);
  if (len < 0) { fclose(f); em_set_err(err, "Cannot read %s.", path); return -1; }
  rewind(f);
  uint8_t *buf = (uint8_t *)malloc((size_t)len + 1);
  if (!buf) { fclose(f); em_set_err(err, "Out of memory reading %s.", path); return -1; }
  size_t got = fread(buf, 1, (size_t)len, f);
  fclose(f);
  if (got != (size_t)len) { free(buf); em_set_err(err, "Cannot read %s.", path); return -1; }
  buf[len] = 0;
  *data = buf;
  *size = (size_t)len;
  return 0;
}
char *em_join_path(const char *dir, const char *name) {
  if (!dir || !dir[0]) return em_strdup(name);
  char last = dir[strlen(dir) - 1];
  const char *sep = EM_PATH_SEP == '\\' ? "\\" : "/";
  return em_strfmt("%s%s%s", dir, last == '/' || last == '\\' ? "" : sep, name);
}
int em_mkdirs(const char *path, char **err) {
  if (!path || !path[0]) return 0;
  char *copy = em_strdup(path);
  if (!copy) { em_set_err(err, "Out of memory."); return -1; }
  size_t len = strlen(copy);
  for (size_t i = 1; i <= len; i++) {
    if (copy[i] != '\0' && copy[i] != '/' && copy[i] != '\\') continue;
    char saved = copy[i];
    copy[i] = '\0';
    if (i > 0 && copy[i - 1] != ':' && em_mkdir_one(copy) != 0 &&
        errno != EEXIST) {
      int e = errno;
      free(copy);
      em_set_err(err, "Cannot create %s: %s", path, strerror(e));
      return -1;
    }
    copy[i] = saved;
  }
  free(copy);
  return 0;
}
int em_ensure_parent(const char *path, char **err) {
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

/* ---- dispatch ---- */
ENTOLI_MEDIA_API void entoli_media_free(char *response) { free(response); }
ENTOLI_MEDIA_API int entoli_media_call(const char *op, const char *request_json,
                                       char **response_json) {
  EM_STORE(&g_cancel, 0);
  if (response_json) *response_json = NULL;
  Sb out;
  sb_init(&out);
  if (!op || !request_json || !response_json) {
    reply_fail(&out, "Missing operation or request.");
    goto done;
  }
  Json j;
  if (json_parse(&j, request_json) != 0) {
    reply_fail(&out, "The request is not valid JSON.");
    goto done;
  }
  const char *dot = strchr(op, '.');
  size_t plen = dot ? (size_t)(dot - op) : 0;
  const char *action = dot ? dot + 1 : "";
  if (!dot || !plen || !*action) reply_fail(&out, "Unknown operation: %s", op);
  else if (plen == 3 && strncmp(op, "pdf", 3) == 0) op_pdf(action, &j, &out);
  else if (plen == 5 && strncmp(op, "media", 5) == 0) op_media(action, &j, &out);
  else if (plen == 5 && strncmp(op, "image", 5) == 0) op_image(action, &j, &out);
  else reply_fail(&out, "Unknown operation: %s", op);
  json_free(&j);
done:
  if (out.fail || !out.p) {
    free(out.p);
    out.p = (char *)malloc(48);
    if (!out.p) return -1;
    strcpy(out.p, "{\"ok\":false,\"error\":\"Out of memory.\"}");
    out.len = strlen(out.p);
  }
  if (!response_json) { free(out.p); return 0; }
  *response_json = out.p;
  return 0;
}
