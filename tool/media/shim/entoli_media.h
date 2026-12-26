/* The ABI between the Dart adapter and the bundled PDFium, FFmpeg and
 * ImageMagick. Every call writes one JSON response, newly allocated, and never
 * throws across the boundary: a failure is a string in that response. */
#ifndef ENTOLI_MEDIA_H
#define ENTOLI_MEDIA_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#if defined(_WIN32)
#define ENTOLI_MEDIA_API __declspec(dllexport)
#else
#define ENTOLI_MEDIA_API __attribute__((visibility("default")))
#endif

/* Runs `op` ("pdf.info", "media.convert", "image.resize", ...) for the
 * non-zero, per-call `call_id` with a JSON request and writes
 * `{"ok":true,"result":...}` or `{"ok":false,"error":"..."}` to
 * *response_json. Returns 0 when a response was written; the caller frees it
 * with entoli_media_free. A write op writes the path the request names as
 * given; callers wanting the destination replaced only on success go through
 * packages/entoli_media, which stages and commits the write. */
ENTOLI_MEDIA_API int entoli_media_call(uint64_t call_id,
                                       const char *op,
                                       const char *request_json,
                                       char **response_json);

ENTOLI_MEDIA_API void entoli_media_free(char *response);

/* Stops the call with `call_id`. Long loops check em_cancelled(), which only
 * matches the call id running on their thread, so one chat cannot stop
 * another's call. */
ENTOLI_MEDIA_API void entoli_media_cancel(uint64_t call_id);

#ifdef __cplusplus
}
#endif

#endif /* ENTOLI_MEDIA_H */
