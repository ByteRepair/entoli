/* Smoke test for the media shim: every operation over the fixtures in the
 * working directory, each result checked for the shape the tools expect. */
#include "entoli_media.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int failures = 0;

static void fail(const char *op, const char *req, const char *got) {
  printf("FAIL %s %s -> %s\n", op, req, got ? got : "(null)");
  failures++;
}

static char *call(const char *op, const char *req) {
  char *response = NULL;
  int rc = entoli_media_call(op, req, &response);
  if (rc != 0 || !response) {
    printf("FAIL %s: rc=%d\n", op, rc);
    failures++;
    return NULL;
  }
  return response;
}

static int ok(const char *op, const char *req, const char *expect) {
  char *response = call(op, req);
  if (!response) return 0;
  int good = strstr(response, "\"ok\":true") != NULL &&
             (!expect || strstr(response, expect) != NULL);
  if (!good) fail(op, req, response);
  entoli_media_free(response);
  return good;
}

static int refuses(const char *op, const char *req) {
  char *response = call(op, req);
  if (!response) return 0;
  int good = strstr(response, "\"ok\":false") != NULL;
  if (!good) fail(op, req, response);
  entoli_media_free(response);
  return good;
}

static int exists(const char *path) {
  FILE *f = fopen(path, "rb");
  if (!f) return 0;
  fseek(f, 0, SEEK_END);
  long size = ftell(f);
  fclose(f);
  return size > 0;
}

static int file_has(const char *path, const char *needle) {
  FILE *f = fopen(path, "rb");
  if (!f) return 0;
  fseek(f, 0, SEEK_END);
  long size = ftell(f);
  rewind(f);
  char *buf = (char *)malloc((size_t)size + 1);
  if (!buf) {
    fclose(f);
    return 0;
  }
  size_t got = fread(buf, 1, (size_t)size, f);
  fclose(f);
  buf[got] = '\0';
  int found = strstr(buf, needle) != NULL;
  free(buf);
  return found;
}

int main(void) {
  printf("==> pdf\n");
  ok("pdf.info", "{\"path\":\"one.pdf\"}", "\"pages\":1");
  ok("pdf.extract_text", "{\"path\":\"one.pdf\"}", "Hello Media");
  ok("pdf.render",
     "{\"path\":\"one.pdf\",\"out_dir\":\"out\",\"pages\":\"1\",\"dpi\":96,\"format\":\"png\"}",
     "page-1.png");
  if (!exists("out/page-1.png")) {
    printf("FAIL pdf.render wrote no out/page-1.png\n");
    failures++;
  }
  ok("pdf.render",
     "{\"path\":\"one.pdf\",\"out_dir\":\"out\",\"format\":\"jpeg\"}",
     "page-1.jpg");
  ok("pdf.split", "{\"path\":\"one.pdf\",\"out_dir\":\"split\"}", "page-1.pdf");
  if (!exists("split/page-1.pdf")) {
    printf("FAIL pdf.split wrote no split/page-1.pdf\n");
    failures++;
  }
  ok("pdf.merge",
     "{\"inputs\":[\"one.pdf\",\"one.pdf\"],\"output\":\"merged.pdf\"}",
     "\"pages\":2");
  ok("pdf.info", "{\"path\":\"merged.pdf\"}", "\"pages\":2");
  ok("pdf.create",
     "{\"output\":\"created.pdf\",\"layout\":[{\"width\":300,\"height\":200,"
     "\"items\":[{\"type\":\"text\",\"text\":\"Made here\",\"x\":20,\"y\":40,"
     "\"size\":16},{\"type\":\"image\",\"path\":\"dots.png\",\"x\":20,"
     "\"y\":80,\"width\":100,\"height\":75}]}]}",
     "created.pdf");
  ok("pdf.info", "{\"path\":\"created.pdf\"}", "\"pages\":1");
  ok("pdf.extract_text", "{\"path\":\"created.pdf\"}", "Made here");
  ok("pdf.fill_form",
     "{\"path\":\"form.pdf\",\"fields\":{\"name\":\"Yiannis\"},"
     "\"output\":\"filled.pdf\"}",
     "\"filled\":1");
  ok("pdf.info", "{\"path\":\"filled.pdf\"}", "\"value\":\"Yiannis\"");
  ok("pdf.fill_form",
     "{\"path\":\"filled.pdf\",\"fields\":{\"name\":\"Yiannis\"},"
     "\"output\":\"flattened.pdf\",\"flatten\":true}",
     "\"filled\":1");
  ok("pdf.info", "{\"path\":\"flattened.pdf\"}", "\"form_fields\":[]");
  refuses("pdf.info", "{\"path\":\"dots.png\"}");
  refuses("pdf.extract_text", "{\"path\":\"one.pdf\",\"pages\":\"99\"}");

  printf("==> media\n");
  ok("media.probe", "{\"path\":\"tone.wav\"}", "\"codec\":\"pcm_s16le\"");
  ok("media.convert", "{\"path\":\"tone.wav\",\"output\":\"tone.m4a\"}",
     "\"audio_codec\":\"aac\"");
  ok("media.probe", "{\"path\":\"tone.m4a\"}", "\"codec\":\"aac\"");
  ok("media.extract_audio",
     "{\"path\":\"tone.m4a\",\"output\":\"back.wav\"}", "back.wav");
  ok("media.probe", "{\"path\":\"back.wav\"}", "\"duration\":1.0");
  ok("media.convert",
     "{\"path\":\"dots.png\",\"output\":\"clip.mp4\",\"video_codec\":\"mpeg4\"}",
     "clip.mp4");
  ok("media.probe", "{\"path\":\"clip.mp4\"}", "\"type\":\"video\"");
  ok("media.thumbnail",
     "{\"path\":\"clip.mp4\",\"output\":\"thumb.png\",\"time\":0}",
     "thumb.png");
  if (!exists("thumb.png")) {
    printf("FAIL media.thumbnail wrote no thumb.png\n");
    failures++;
  }
  ok("media.concat",
     "{\"inputs\":[\"tone.wav\",\"tone.wav\"],\"output\":\"joined.wav\"}",
     "joined.wav");
  ok("media.probe", "{\"path\":\"joined.wav\"}", "\"duration\":2.0");
  refuses("media.convert",
          "{\"path\":\"tone.wav\",\"output\":\"bad.xyz\"}");
  refuses("media.convert",
          "{\"path\":\"tone.wav\",\"output\":\"tone.mp3\"}");
  refuses("media.probe", "{\"path\":\"missing.wav\"}");

  printf("==> image\n");
  ok("image.identify", "{\"path\":\"dots.png\"}", "\"width\":32");
  ok("image.convert", "{\"path\":\"dots.png\",\"output\":\"dots.jpg\"}",
     "dots.jpg");
  if (!exists("dots.jpg")) {
    printf("FAIL image.convert wrote no dots.jpg\n");
    failures++;
  }
  ok("image.resize",
     "{\"path\":\"dots.png\",\"output\":\"small.png\",\"width\":16}",
     "\"width\":16,\"height\":12");
  ok("image.resize",
     "{\"path\":\"dots.png\",\"output\":\"boxed.png\",\"width\":64,"
     "\"height\":64,\"fit\":\"contain\",\"background\":\"#ffffff\"}",
     "\"width\":64,\"height\":64");
  ok("image.crop",
     "{\"path\":\"dots.png\",\"output\":\"crop.png\",\"width\":10,"
     "\"height\":10}",
     "\"width\":10,\"height\":10");
  ok("image.rotate",
     "{\"path\":\"dots.png\",\"output\":\"rot.png\",\"degrees\":90}",
     "\"width\":24,\"height\":32");
  ok("image.composite",
     "{\"path\":\"dots.png\",\"overlay\":\"overlay.png\",\"output\":\"comp.png\"}",
     "comp.png");
  ok("image.montage",
     "{\"inputs\":[\"dots.png\",\"dots.png\",\"dots.png\"],"
     "\"output\":\"montage.png\",\"width\":32,\"height\":24}",
     "montage.png");
  ok("image.strip", "{\"path\":\"dots.png\",\"output\":\"stripped.png\"}",
     "stripped.png");
  refuses("image.identify", "{\"path\":\"tone.wav\"}");

  if (failures) {
    printf("%d FAILURES\n", failures);
    return 1;
  }
  printf("all media ops passed\n");
  return 0;
}
