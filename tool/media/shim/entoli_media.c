#include "entoli_media.h"
#include "shim.h"

/* ---- cancellation ---- */
#if defined(_MSC_VER)
#include <intrin.h>
#define EM_STORE(p, v) \
  ((void)_InterlockedExchange64((volatile long long *)(p), (long long)(v)))
#define EM_LOAD(p) \
  ((uint64_t)_InterlockedCompareExchange64((volatile long long *)(p), 0, 0))
#define EM_FETCH_ADD(p) \
  ((uint64_t)_InterlockedExchangeAdd64((volatile long long *)(p), 1))
#elif defined(__GNUC__) || defined(__clang__)
#define EM_STORE(p, v) __atomic_store_n((p), (v), __ATOMIC_RELAXED)
#define EM_LOAD(p) __atomic_load_n((p), __ATOMIC_RELAXED)
#define EM_FETCH_ADD(p) __atomic_fetch_add((p), 1, __ATOMIC_RELAXED)
#else
#define EM_STORE(p, v) (*(p) = (v))
#define EM_LOAD(p) (*(p))
#define EM_FETCH_ADD(p) ((*(p))++)
#endif
#if defined(_MSC_VER)
#define EM_THREAD_LOCAL __declspec(thread)
#else
#define EM_THREAD_LOCAL _Thread_local
#endif
#define EM_CANCEL_SLOTS 16
static uint64_t g_cancel_ids[EM_CANCEL_SLOTS];
static uint64_t g_cancel_next = 0;
static EM_THREAD_LOCAL uint64_t t_call_id = 0;
void entoli_media_cancel(uint64_t call_id) {
  if (!call_id) return;
  uint64_t slot = EM_FETCH_ADD(&g_cancel_next) % EM_CANCEL_SLOTS;
  EM_STORE(&g_cancel_ids[slot], call_id);
}
int em_cancelled(void) {
  if (!t_call_id) return 0;
  for (int i = 0; i < EM_CANCEL_SLOTS; i++)
    if (EM_LOAD(&g_cancel_ids[i]) == t_call_id) return 1;
  return 0;
}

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
  j->doc = yyjson_read(text, strlen(text), YYJSON_READ_NOFLAG);
  if (!j->doc) return -1;
  yyjson_val *root = yyjson_doc_get_root(j->doc);
  if (!yyjson_is_obj(root)) {
    yyjson_doc_free(j->doc);
    j->doc = NULL;
    return -1;
  }
  j->root = root;
  return 0;
}
void json_free(Json *j) {
  if (j->doc) yyjson_doc_free(j->doc);
  j->doc = NULL;
  j->root = NULL;
}
const yyjson_val *json_member(const yyjson_val *obj, const char *key) {
  if (!obj || !key || !yyjson_is_obj(obj)) return NULL;
  return yyjson_obj_get(obj, key);
}
int json_array_len(const yyjson_val *arr) {
  return arr && yyjson_is_arr(arr) ? (int)yyjson_arr_size(arr) : 0;
}
const yyjson_val *json_array_at(const yyjson_val *arr, int index) {
  if (index < 0 || !arr || !yyjson_is_arr(arr)) return NULL;
  return yyjson_arr_get(arr, (size_t)index);
}
int json_string_dup(const yyjson_val *val, char **out) {
  if (out) *out = NULL;
  if (!val || !yyjson_is_str(val)) return -1;
  const char *s = yyjson_get_str(val);
  size_t len = yyjson_get_len(val);
  if (!s || memchr(s, '\0', len)) return -1;
  char *copy = (char *)malloc(len + 1);
  if (!copy) return -2;
  if (len) memcpy(copy, s, len);
  copy[len] = '\0';
  if (out) *out = copy;
  else free(copy);
  return 0;
}
int json_int(const yyjson_val *val, int fallback) {
  if (!val || !yyjson_is_int(val)) return fallback;
  if (yyjson_is_sint(val)) {
    int64_t v = yyjson_get_sint(val);
    return v < INT32_MIN || v > INT32_MAX ? fallback : (int)v;
  }
  uint64_t v = yyjson_get_uint(val);
  return v > (uint64_t)INT32_MAX ? fallback : (int)v;
}
double json_double(const yyjson_val *val, double fallback) {
  if (!val || !yyjson_is_num(val)) return fallback;
  double v = yyjson_get_num(val);
  return isfinite(v) ? v : fallback;
}
int json_bool(const yyjson_val *val, int fallback) {
  if (!val || !yyjson_is_bool(val)) return fallback;
  return yyjson_get_bool(val) ? 1 : 0;
}
int json_get_str(const yyjson_val *obj, const char *key, char **out) {
  return json_string_dup(json_member(obj, key), out);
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
  /* The separator the caller wrote the directory with, so a path comes back
   * in one style rather than as d/e\name on Windows. */
  const char *sep = EM_PATH_SEP == '\\' ? "\\" : "/";
  if (strchr(dir, '/')) sep = "/";
  else if (strchr(dir, '\\')) sep = "\\";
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
ENTOLI_MEDIA_API int entoli_media_call(uint64_t call_id, const char *op,
                                       const char *request_json,
                                       char **response_json) {
  t_call_id = call_id;
  if (response_json) *response_json = NULL;
  Sb out;
  sb_init(&out);
  if (em_cancelled()) {
    reply_fail(&out, "Stopped.");
    goto done;
  }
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
  t_call_id = 0;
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
