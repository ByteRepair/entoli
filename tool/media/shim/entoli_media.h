/* The ABI between the Dart adapter and the bundled PDFium, FFmpeg and
 * ImageMagick. Every call writes one JSON response, newly allocated, and never
 * throws across the boundary: a failure is a string in that response. */
#ifndef ENTOLI_MEDIA_H
#define ENTOLI_MEDIA_H

#ifdef __cplusplus
extern "C" {
#endif

#if defined(_WIN32)
#define ENTOLI_MEDIA_API __declspec(dllexport)
#else
#define ENTOLI_MEDIA_API __attribute__((visibility("default")))
#endif

/* Runs `op` ("pdf.info", "media.convert", "image.resize", ...) with a JSON
 * request and writes `{"ok":true,"result":...}` or
 * `{"ok":false,"error":"..."}` to *response_json. Returns 0 when a response was
 * written; the caller frees it with entoli_media_free. */
ENTOLI_MEDIA_API int entoli_media_call(const char *op,
                                       const char *request_json,
                                       char **response_json);

ENTOLI_MEDIA_API void entoli_media_free(char *response);

/* The cancel flag long loops check. Raised from the UI isolate while the
 * worker isolate is inside a call, cleared before each call starts. */
ENTOLI_MEDIA_API void entoli_media_cancel(void);
ENTOLI_MEDIA_API void entoli_media_reset_cancel(void);

#ifdef __cplusplus
}
#endif

#endif /* ENTOLI_MEDIA_H */
