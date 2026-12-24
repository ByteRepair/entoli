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
  size_t len;
  size_t cap;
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
void sb_json_u16(Sb *b, const uint16_t *ws, size_t count);
/* Takes ownership of `p`, which must come from malloc. */
void sb_take(Sb *b, char *p);

/* ---- JSON request ---- */

typedef struct {
  const char *text;
  jsmntok_t *toks;
  int n;
  int root;
} Json;

int json_parse(Json *j, const char *text);
void json_free(Json *j);
int json_member(const Json *j, int obj, const char *key);
int json_array_len(const Json *j, int arr);
int json_array_at(const Json *j, int arr, int index);
int json_object_len(const Json *j, int obj);
/* The `index`th member's key text and value token; -1 past the end. */
int json_object_at(const Json *j, int obj, int index, const char **key,
                   int *key_len, int *value);
/* The `index`th member's unescaped key and its value token; 0 on success. */
int json_key_dup(const Json *j, int obj, int index, char **key, int *value);
/* Any scalar as a malloc'd UTF-8 string (numbers, booleans included). */
int json_scalar_dup(const Json *j, int tok, char **out);
int json_string_dup(const Json *j, int tok, char **out);
int json_int(const Json *j, int tok, int fallback);
int64_t json_int64(const Json *j, int tok, int64_t fallback);
double json_double(const Json *j, int tok, double fallback);
int json_bool(const Json *j, int tok, int fallback);
int json_is_null(const Json *j, int tok);
/* Token of a member of the object at `obj`, or -1. */
int json_get(const Json *j, int obj, const char *key);
/* Member as a malloc'd string; 0 when present and a string. */
int json_get_str(const Json *j, int obj, const char *key, char **out);

/* ---- replies ---- */

void reply_ok_begin(Sb *out);
void reply_ok_end(Sb *out);
void reply_fail(Sb *out, const char *fmt, ...);
void reply_fail_take(Sb *out, char *err);
void reply_cancel(Sb *out);
int em_cancelled(void);

/* ---- small helpers ---- */

void em_set_err(char **err, const char *fmt, ...);
char *em_strdup(const char *s);
char *em_strfmt(const char *fmt, ...);
const char *em_basename(const char *path);
const char *em_extension(const char *path);
int em_ends_with_ci(const char *s, const char *suffix);
int em_ci_eq(const char *a, const char *b);
int em_read_file(const char *path, uint8_t **data, size_t *size, char **err);
int em_write_file(const char *path, const void *data, size_t size, char **err);
int em_mkdirs(const char *path, char **err);
char *em_join_path(const char *dir, const char *name);

/* ---- image pixels over FFmpeg (media.c) ---- */

typedef struct {
  uint8_t *rgba;
  int width;
  int height;
} EmImage;

void em_image_free(EmImage *img);
int em_decode_image(const char *path, EmImage *out, char **err);
int em_encode_image(const char *path, const char *format, int quality,
                    const uint8_t *rgba, int width, int height, char **err);
/* JSON array of the image encoders this build carries. */
void em_image_encoder_names(Sb *sb);

/* ---- ops ---- */

int op_pdf(const char *action, const Json *j, Sb *out);
int op_media(const char *action, const Json *j, Sb *out);
int op_image(const char *action, const Json *j, Sb *out);

#endif /* ENTOLI_SHIM_H */
