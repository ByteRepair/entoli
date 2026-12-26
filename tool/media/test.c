/* Smoke test for the media shim: writes its own inputs (a one-page PDF with
 * "Hello Media" and a one-second 8000 Hz mono WAV), then runs every operation
 * and checks the shapes the tools expect. */
#include "entoli_media.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int failures = 0;

static uint64_t next_call_id = 1;

static char *call_id(uint64_t id, const char *op, const char *req) {
  char *response = NULL;
  int rc = entoli_media_call(id, op, req, &response);
  if (rc != 0 || !response) {
    printf("FAIL %s: rc=%d\n", op, rc);
    failures++;
  }
  return response;
}

static char *call(const char *op, const char *req) {
  return call_id(next_call_id++, op, req);
}

static void check_stopped(uint64_t id, const char *op, const char *req) {
  char *response = call_id(id, op, req);
  if (!response) return;
  if (!strstr(response, "\"ok\":false") ||
      !strstr(response, "\"error\":\"Stopped.\"")) {
    printf("FAIL %s was not stopped -> %s\n", op, response);
    failures++;
  }
  entoli_media_free(response);
}

static int verdict(const char *op, const char *req, const char *expect, int want_ok) {
  char *response = call(op, req);
  if (!response) return 0;
  int good = strstr(response, want_ok ? "\"ok\":true" : "\"ok\":false") != NULL;
  if (good && !want_ok)
    good = strstr(response, "\"error\":\"") && !strstr(response, "\"error\":\"\"");
  if (good && expect) good = strstr(response, expect) != NULL;
  if (!good) {
    printf("FAIL %s %s -> %s\n", op, req, response);
    failures++;
  }
  entoli_media_free(response);
  return good;
}

static int ok(const char *op, const char *req, const char *expect) {
  return verdict(op, req, expect, 1);
}

static int refuses(const char *op, const char *req, const char *expect) {
  return verdict(op, req, expect, 0);
}

static void have(const char *path) {
  FILE *f = fopen(path, "rb");
  long size = 0;
  if (f) { fseek(f, 0, SEEK_END); size = ftell(f); fclose(f); }
  if (size <= 0) {
    printf("FAIL no %s was written\n", path);
    failures++;
  }
}

/* A one-page PDF with the text "Hello Media". */
static void write_pdf(const char *path) {
  FILE *f = fopen(path, "wb");
  if (!f) return;
  const char *text = "BT /F1 24 Tf 30 100 Td (Hello Media) Tj ET\n";
  const char *body[] = {
      "1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n",
      "2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n",
      "3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 200] "
      "/Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>\nendobj\n",
      "4 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>\nendobj\n"};
  long off[6];
  fprintf(f, "%%PDF-1.4\n");
  for (int i = 0; i < 4; i++) {
    off[i + 1] = ftell(f);
    fputs(body[i], f);
  }
  off[5] = ftell(f);
  fprintf(f, "5 0 obj\n<< /Length %zu >>\nstream\n%s", strlen(text), text);
  fputs("endstream\nendobj\n", f);
  long xref = ftell(f);
  fprintf(f, "xref\n0 6\n0000000000 65535 f \n");
  for (int i = 1; i <= 5; i++) fprintf(f, "%010ld 00000 n \n", off[i]);
  fprintf(f, "trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n%ld\n%%%%EOF\n", xref);
  fclose(f);
}

/* A one-second 8000 Hz mono 16-bit PCM WAV. */
static void write_wav(const char *path) {
  FILE *f = fopen(path, "wb");
  if (!f) return;
  unsigned rate = 8000, samples = rate, data = samples * 2, riff = 36 + data;
  unsigned char h[44] = {'R', 'I', 'F', 'F', 0, 0, 0, 0, 'W', 'A', 'V', 'E',
                         'f', 'm', 't', ' ', 16, 0, 0, 0, 1, 0, 1, 0,
                         0, 0, 0, 0, 0, 0, 0, 0, 2, 0, 16, 0,
                         'd', 'a', 't', 'a', 0, 0, 0, 0};
  unsigned vals[] = {riff, rate, rate * 2, data};
  const int at[] = {4, 24, 28, 40};
  for (int i = 0; i < 4; i++) {
    for (int k = 0; k < 4; k++)
      h[at[i] + k] = (unsigned char)(vals[i] >> (8 * k));
  }
  fwrite(h, 1, sizeof h, f);
  for (unsigned i = 0; i < samples; i++) {
    short s = (i % 20 < 10) ? 8000 : -8000;
    fputc(s & 0xff, f);
    fputc((s >> 8) & 0xff, f);
  }
  fclose(f);
}

int main(void) {
  write_pdf("one.pdf");
  write_wav("tone.wav");

  printf("==> pdf\n");
  ok("pdf.info", "{\"path\":\"one.pdf\"}", "\"pages\":1");
  ok("pdf.extract_text", "{\"path\":\"one.pdf\"}", "Hello Media");
  ok("pdf.render", "{\"path\":\"one.pdf\",\"out_dir\":\"out\",\"pages\":\"1\",\"dpi\":96,\"format\":\"PNG\"}", "page-1.png");
  have("out/page-1.png");
  ok("pdf.render", "{\"path\":\"one.pdf\",\"out_dir\":\"out\",\"format\":\"jpeg\"}", "page-1.jpg");
  have("out/page-1.jpg");
  ok("pdf.render", "{\"path\":\"one.pdf\",\"out_dir\":\"d/e\",\"dpi\":72}", "d/e/page-1.png");
  have("d/e/page-1.png");
  ok("pdf.merge", "{\"inputs\":[\"one.pdf\",\"one.pdf\"],\"output\":\"merged.pdf\"}", "\"pages\":2");
  ok("pdf.info", "{\"path\":\"merged.pdf\"}", "\"pages\":2");

  printf("==> media\n");
  ok("media.probe", "{\"path\":\"tone.wav\"}", "\"codec\":\"pcm_s16le\"");
  ok("media.convert", "{\"path\":\"tone.wav\",\"output\":\"tone.m4a\"}", "\"audio_codec\":\"aac\"");
  ok("media.probe", "{\"path\":\"tone.m4a\"}", "\"codec\":\"aac\"");
  ok("media.convert", "{\"path\":\"tone.wav\",\"output\":\"tone.ogg\"}", "\"audio_codec\":\"opus\"");
  ok("media.convert", "{\"path\":\"tone.wav\",\"output\":\"nested/tone.m4a\"}", "\"audio_codec\":\"aac\"");
  have("nested/tone.m4a");
  ok("media.convert", "{\"path\":\"out/page-1.png\",\"output\":\"clip.mp4\",\"video_codec\":\"mpeg4\"}", "clip.mp4");
  ok("media.probe", "{\"path\":\"clip.mp4\"}", "\"type\":\"video\"");
  ok("media.thumbnail", "{\"path\":\"clip.mp4\",\"output\":\"thumb.png\",\"time\":0}", "\"width\":");
  have("thumb.png");

  printf("==> image\n");
  ok("image.identify", "{\"path\":\"out/page-1.png\"}", "\"width\":");
  ok("image.convert", "{\"path\":\"out/page-1.png\",\"output\":\"page.jpg\"}", "\"width\":");
  have("page.jpg");
  ok("image.convert", "{\"path\":\"out/page-1.png\",\"output\":\"nested/page.jpg\"}", "\"width\":");
  have("nested/page.jpg");
  ok("image.resize", "{\"path\":\"out/page-1.png\",\"output\":\"small.png\",\"width\":100}", "\"width\":100,");
  ok("image.resize", "{\"path\":\"out/page-1.png\",\"output\":\"boxed.png\",\"width\":50,\"height\":50,\"fit\":\"fill\"}", "\"width\":50,\"height\":50");
  ok("image.crop", "{\"path\":\"out/page-1.png\",\"output\":\"crop.png\",\"width\":40,\"height\":30}", "\"width\":40,\"height\":30");
  ok("image.rotate", "{\"path\":\"out/page-1.png\",\"output\":\"rot.png\",\"degrees\":90,\"background\":\"#ffffff\"}", "\"width\":");

  printf("==> refusals\n");
  refuses("pdf.info", "{\"path\":\"out/page-1.png\"}", "is not a PDF");
  refuses("pdf.extract_text", "{\"path\":\"one.pdf\",\"pages\":\"99\"}", "outside the document");
  refuses("pdf.extract_text", "{\"path\":\"one.pdf\",\"pages\":3}", "pages must be a string");
  refuses("media.thumbnail", "{\"path\":\"clip.mp4\",\"output\":\"late.png\",\"time\":99}", "No frame at that time");
  refuses("media.convert", "{\"path\":\"tone.wav\",\"output\":\"bad.xyz\"}", "Unknown output format");
  refuses("media.convert", "{\"path\":\"tone.wav\",\"output\":\"tone.mp3\"}", "No audio encoder");
  refuses("image.rotate", "{\"path\":\"out/page-1.png\",\"output\":\"r.png\",\"degrees\":90,\"background\":\"notacolour\"}", "background colour");
  refuses("media.probe", "{\"path\":\"missing.wav\"}", "Cannot open the media");
  refuses("image.identify", "{\"path\":\"tone.wav\"}", "holds no image stream");
  refuses("pdf.info", "{", "not valid JSON");
  refuses("pdf.info", "{\"path\":\"one.pdf\",}", "not valid JSON");
  refuses("pdf.info", "{\"path\":123}", "needs a path");
  refuses("pdf.info", "{\"path\":\"one.pdf\",\"dpi\":NaN}", "not valid JSON");
  refuses("media.convert", "{\"path\":\"tone.wav\",\"output\":42}",
          "needs path and output");

  printf("==> cancellation\n");
  uint64_t cancelled = next_call_id++;
  entoli_media_cancel(cancelled);
  check_stopped(cancelled, "image.identify", "{\"path\":\"out/page-1.png\"}");
  check_stopped(cancelled, "pdf.info", "{\"path\":\"one.pdf\"}");
  ok("image.identify", "{\"path\":\"out/page-1.png\"}", "\"width\":");

  if (failures) {
    printf("%d FAILURES\n", failures);
    return 1;
  }
  printf("all media ops passed\n");
  return 0;
}
