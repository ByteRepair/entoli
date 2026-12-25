/* Shared plumbing for the media shim: a JSON string builder, a jsmn-backed
 * request reader, the reply shapes and small file helpers. */
#ifndef ENTOLI_SHIM_H
#define ENTOLI_SHIM_H

#include <ctype.h>
#include <errno.h>
#include <math.h>
#include <stdarg.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* Types and declarations only; jsmn_impl.c holds the one definition. */
#define JSMN_HEADER
#include "jsmn.h"
#undef JSMN_HEADER

#if defined(_WIN32)
#include <direct.h>
#include <io.h>
#define EM_PATH_SEP '\\'
#define em_mkdir_one(p) _mkdir(p)
#else
#include <sys/stat.h>
#include <sys/types.h>
#define EM_PATH_SEP '/'
#define em_mkdir_one(p) mkdir(p, 0755)
#endif

/* ---- string builder ---- */
typedef struct {
  char *p;
  size_t len, cap;
  int fail;
} Sb;

void sb_init(Sb *b);
void sb_free(Sb *b);
void sb_putc(Sb *b, char c);
void sb_putn(Sb *b, const char *s, size_t n);
void sb_puts(Sb *b, const char *s);
void sb_printf(Sb *b, const char *fmt, ...);
void sb_json_strn(Sb *b, const char *s, size_t n);
void sb_json_str(Sb *b, const char *s);
/* One code point as UTF-8; UTF-16 units (NULs dropped) as UTF-8, plain or
 * JSON-quoted. */
void sb_put_utf8(Sb *b, uint32_t cp);
void sb_put_u16(Sb *b, const uint16_t *ws, size_t count);
void sb_json_u16(Sb *b, const uint16_t *ws, size_t count);

/* ---- JSON request ---- */
typedef struct {
  const char *text;
  jsmntok_t *toks;
  int n, root;
} Json;

int json_parse(Json *j, const char *text);
void json_free(Json *j);
int json_member(const Json *j, int obj, const char *key);
int json_array_len(const Json *j, int arr);
int json_array_at(const Json *j, int arr, int index);
int json_string_dup(const Json *j, int tok, char **out);
int json_int(const Json *j, int tok, int fallback);
double json_double(const Json *j, int tok, double fallback);
int json_bool(const Json *j, int tok, int fallback);
/* Member as a malloc'd string; 0 when present and a string. */
int json_get_str(const Json *j, int obj, const char *key, char **out);

/* ---- replies ---- */
void reply_ok_begin(Sb *out);
void reply_ok_end(Sb *out);
void reply_fail(Sb *out, const char *fmt, ...);
void reply_fail_take(Sb *out, char *err);
/* Wraps res as the result of an ok reply and frees it. */
void reply_result(Sb *out, Sb *res);
int em_cancelled(void);

/* ---- small helpers ---- */
void em_set_err(char **err, const char *fmt, ...);
char *em_strdup(const char *s);
char *em_strfmt(const char *fmt, ...);
const char *em_basename(const char *path);
const char *em_extension(const char *path);
int em_ci_eq(const char *a, const char *b);
int em_read_file(const char *path, uint8_t **data, size_t *size, char **err);
int em_mkdirs(const char *path, char **err);
int em_ensure_parent(const char *path, char **err);
char *em_join_path(const char *dir, const char *name);

/* ---- image pixels over FFmpeg (media.c) ---- */
typedef struct {
  uint8_t *rgba;
  int width, height;
} EmImage;

void em_image_free(EmImage *img);
int em_decode_image(const char *path, EmImage *out, char **err);
int em_encode_image(const char *path, const char *format, int quality,
                    const uint8_t *rgba, int width, int height, char **err);
/* Fit sw x sh within mw x mh keeping the aspect ratio; mw or mh <= 0 is
 * unset. upscale enlarges an image smaller than the box. */
void em_fit(int sw, int sh, int mw, int mh, int upscale, int *dw, int *dh);

/* ---- ops ---- */
int op_pdf(const char *action, const Json *j, Sb *out);
int op_media(const char *action, const Json *j, Sb *out);
int op_image(const char *action, const Json *j, Sb *out);

#endif /* ENTOLI_SHIM_H */
