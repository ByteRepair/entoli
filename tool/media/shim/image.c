/* Image operations over ImageMagick's MagickWand. FFmpeg decodes the input to
 * RGBA and encodes the result, since the bundled ImageMagick has no delegates
 * and so reads and writes only its own formats. */
#include "shim.h"

#include <MagickWand/MagickWand.h>

#define FAIL(...) do { em_set_err(&err, __VA_ARGS__); goto done; } while (0)

static int g_im_ready = 0;

static void im_init(void) {
  if (g_im_ready) return;
  MagickWandGenesis();
  g_im_ready = 1;
}

static MagickBooleanType im_progress(const char *text,
                                     const MagickOffsetType offset,
                                     const MagickSizeType span, void *data) {
  (void)text;
  (void)offset;
  (void)span;
  (void)data;
  return em_cancelled() ? MagickFalse : MagickTrue;
}

static int im_cancelled(char **err) {
  if (!em_cancelled()) return 0;
  em_set_err(err, "Stopped.");
  return 1;
}

static void im_watch(MagickWand *w) {
  (void)MagickSetImageProgressMonitor(w, im_progress, NULL);
}

static void wand_err(MagickWand *wand, const char *what, char **err) {
  if (!err || *err) return;
  ExceptionType severity;
  char *desc = MagickGetException(wand, &severity);
  if (desc) {
    em_set_err(err, "%s: %s", what, desc);
    MagickRelinquishMemory(desc);
  } else {
    em_set_err(err, "%s.", what);
  }
}

static MagickWand *load_wand(const char *path, char **err) {
  EmImage pixels;
  if (em_decode_image(path, &pixels, err) != 0) return NULL;
  if (im_cancelled(err)) {
    em_image_free(&pixels);
    return NULL;
  }
  MagickWand *w = NewMagickWand();
  if (!w) {
    em_image_free(&pixels);
    em_set_err(err, "Out of memory.");
    return NULL;
  }
  if (!MagickConstituteImage(w, (size_t)pixels.width, (size_t)pixels.height,
                             "RGBA", CharPixel, pixels.rgba)) {
    if (!im_cancelled(err)) wand_err(w, "Cannot read the image pixels", err);
    w = DestroyMagickWand(w);
    em_image_free(&pixels);
    return NULL;
  }
  em_image_free(&pixels);
  if (im_cancelled(err)) {
    w = DestroyMagickWand(w);
    return NULL;
  }
  return w;
}

static int export_wand(MagickWand *w, EmImage *out, char **err) {
  memset(out, 0, sizeof(*out));
  if (im_cancelled(err)) return -1;
  size_t cw = MagickGetImageWidth(w), ch = MagickGetImageHeight(w);
  if (cw == 0 || ch == 0 || cw > 50000 || ch > 50000) {
    em_set_err(err, "The image is empty or too large.");
    return -1;
  }
  uint8_t *rgba = (uint8_t *)malloc(cw * ch * 4);
  if (!rgba) { em_set_err(err, "Out of memory."); return -1; }
  im_watch(w);
  if (!MagickExportImagePixels(w, 0, 0, cw, ch, "RGBA", CharPixel, rgba)) {
    if (!im_cancelled(err)) wand_err(w, "Cannot export the image pixels", err);
    free(rgba);
    return -1;
  }
  if (im_cancelled(err)) {
    free(rgba);
    return -1;
  }
  out->rgba = rgba;
  out->width = (int)cw;
  out->height = (int)ch;
  return 0;
}

static void image_reply(Sb *out, const char *output, int width, int height) {
  Sb res;
  sb_init(&res);
  sb_puts(&res, "{\"output\":");
  sb_json_str(&res, output);
  sb_printf(&res, ",\"width\":%d,\"height\":%d}", width, height);
  reply_result(out, &res);
}

/* Encodes img to output, replies with its size and frees the pixels. */
static int encode_reply(Sb *out, const char *output, const char *format,
                        int quality, EmImage *img, char **err) {
  if (im_cancelled(err)) {
    em_image_free(img);
    return -1;
  }
  const char *f = format && *format ? format : em_extension(output);
  if (quality <= 0) quality = 90;
  int w = img->width, h = img->height;
  int r = em_encode_image(output, f, quality, img->rgba, w, h, err);
  em_image_free(img);
  if (r == 0 && !im_cancelled(err)) image_reply(out, output, w, h);
  return r;
}

/* Exports the wand's pixels, encodes them and destroys the wand. */
static void finish_wand(Sb *out, MagickWand **wand, const char *output,
                        const char *format, int quality, char **err) {
  EmImage img;
  memset(&img, 0, sizeof(img));
  if (export_wand(*wand, &img, err) == 0)
    encode_reply(out, output, format, quality, &img, err);
  em_image_free(&img);
  *wand = DestroyMagickWand(*wand);
}

/* ---- identify ---- */

static int image_identify(const Json *j, Sb *out) {
  char *path = NULL, *err = NULL;
  EmImage img;
  memset(&img, 0, sizeof(img));
  if (json_get_str(j->root, "path", &path) != 0 || !path)
    FAIL("image.identify needs a path.");
  if (em_decode_image(path, &img, &err) != 0) goto done;
  int alpha = 0;
  size_t n = (size_t)img.width * (size_t)img.height;
  for (size_t i = 0; i < n && !alpha; i++) {
    if ((i & 0xffff) == 0 && im_cancelled(&err)) goto done;
    if (img.rgba[i * 4 + 3] != 255) alpha = 1;
  }
  if (im_cancelled(&err)) goto done;
  char fmt[64];
  const char *ext = em_extension(path);
  size_t k = 0;
  for (; ext[k] && k + 1 < sizeof(fmt); k++)
    fmt[k] = (char)toupper((unsigned char)ext[k]);
  fmt[k] = '\0';
  Sb res;
  sb_init(&res);
  sb_puts(&res, "{\"format\":");
  sb_json_str(&res, fmt[0] ? fmt : "image");
  sb_printf(&res, ",\"width\":%d,\"height\":%d,\"alpha\":%s,\"colorspace\":"
                  "\"sRGB\",\"depth\":8}",
            img.width, img.height, alpha ? "true" : "false");
  reply_result(out, &res);
done:
  em_image_free(&img);
  free(path);
  if (err) reply_fail_take(out, err);
  return 0;
}

/* ---- convert ---- */

static int image_convert(const Json *j, Sb *out) {
  char *path = NULL, *output = NULL, *format = NULL, *err = NULL;
  EmImage img;
  memset(&img, 0, sizeof(img));
  if (json_get_str(j->root, "path", &path) != 0 || !path ||
      json_get_str(j->root, "output", &output) != 0 || !output)
    FAIL("image.convert needs path and output.");
  json_get_str(j->root, "format", &format);
  int quality = json_int(json_member(j->root, "quality"), 90);
  if (em_decode_image(path, &img, &err) != 0) goto done;
  if (im_cancelled(&err)) goto done;
  encode_reply(out, output, format, quality, &img, &err);
done:
  em_image_free(&img);
  free(path); free(output); free(format);
  if (err) reply_fail_take(out, err);
  return 0;
}

/* ---- resize ---- */

static int image_resize(const Json *j, Sb *out) {
  char *path = NULL, *output = NULL, *format = NULL, *fit = NULL, *err = NULL;
  MagickWand *wand = NULL;
  int mw = json_int(json_member(j->root, "width"), 0);
  int mh = json_int(json_member(j->root, "height"), 0);
  if (json_get_str(j->root, "path", &path) != 0 || !path ||
      json_get_str(j->root, "output", &output) != 0 || !output ||
      (mw <= 0 && mh <= 0))
    FAIL("image.resize needs path, output and width or height.");
  json_get_str(j->root, "format", &format);
  json_get_str(j->root, "fit", &fit);
  int quality = json_int(json_member(j->root, "quality"), 90);
  wand = load_wand(path, &err);
  if (!wand) goto done;
  int sw = (int)MagickGetImageWidth(wand), sh = (int)MagickGetImageHeight(wand);
  int dw = sw, dh = sh;
  if (fit && em_ci_eq(fit, "fill")) {
    dw = mw > 0 ? mw : sw;
    dh = mh > 0 ? mh : sh;
  } else {
    em_fit(sw, sh, mw, mh, 1, &dw, &dh);
  }
  if (dw < 1) dw = 1;
  if (dh < 1) dh = 1;
  if (im_cancelled(&err)) goto done;
  im_watch(wand);
  if (!MagickResizeImage(wand, (size_t)dw, (size_t)dh, LanczosFilter)) {
    if (!im_cancelled(&err)) wand_err(wand, "Cannot resize", &err);
    goto done;
  }
  if (im_cancelled(&err)) goto done;
  finish_wand(out, &wand, output, format, quality, &err);
done:
  if (wand) wand = DestroyMagickWand(wand);
  free(path); free(output); free(format); free(fit);
  if (err) reply_fail_take(out, err);
  return 0;
}

/* ---- crop ---- */

static int image_crop(const Json *j, Sb *out) {
  char *path = NULL, *output = NULL, *format = NULL, *err = NULL;
  MagickWand *wand = NULL;
  int w = json_int(json_member(j->root, "width"), 0);
  int h = json_int(json_member(j->root, "height"), 0);
  if (json_get_str(j->root, "path", &path) != 0 || !path ||
      json_get_str(j->root, "output", &output) != 0 || !output || w <= 0 ||
      h <= 0)
    FAIL("image.crop needs path, output, width and height.");
  json_get_str(j->root, "format", &format);
  int quality = json_int(json_member(j->root, "quality"), 90);
  wand = load_wand(path, &err);
  if (!wand) goto done;
  int sw = (int)MagickGetImageWidth(wand), sh = (int)MagickGetImageHeight(wand);
  if (w > sw) w = sw;
  if (h > sh) h = sh;
  int x = json_int(json_member(j->root, "x"), (sw - w) / 2);
  int y = json_int(json_member(j->root, "y"), (sh - h) / 2);
  if (x < 0) x = 0;
  if (y < 0) y = 0;
  if (x > sw - w) x = sw - w;
  if (y > sh - h) y = sh - h;
  if (im_cancelled(&err)) goto done;
  im_watch(wand);
  if (!MagickCropImage(wand, (size_t)w, (size_t)h, (ssize_t)x, (ssize_t)y)) {
    if (!im_cancelled(&err)) wand_err(wand, "Cannot crop", &err);
    goto done;
  }
  if (im_cancelled(&err)) goto done;
  finish_wand(out, &wand, output, format, quality, &err);
done:
  if (wand) wand = DestroyMagickWand(wand);
  free(path); free(output); free(format);
  if (err) reply_fail_take(out, err);
  return 0;
}

/* ---- rotate ---- */

static int image_rotate(const Json *j, Sb *out) {
  char *path = NULL, *output = NULL, *format = NULL, *background = NULL,
       *err = NULL;
  MagickWand *wand = NULL;
  PixelWand *bg = NULL;
  if (json_get_str(j->root, "path", &path) != 0 || !path ||
      json_get_str(j->root, "output", &output) != 0 || !output)
    FAIL("image.rotate needs path and output.");
  double degrees = json_double(json_member(j->root, "degrees"), 0);
  json_get_str(j->root, "format", &format);
  json_get_str(j->root, "background", &background);
  int quality = json_int(json_member(j->root, "quality"), 90);
  wand = load_wand(path, &err);
  if (!wand) goto done;
  bg = NewPixelWand();
  if (!bg) { em_set_err(&err, "Out of memory."); goto done; }
  const char *colour = background && *background ? background : "none";
  if (!PixelSetColor(bg, colour)) {
    em_set_err(&err, "Not a known background colour: %s", colour);
    goto done;
  }
  if (im_cancelled(&err)) goto done;
  im_watch(wand);
  if (!MagickRotateImage(wand, bg, degrees)) {
    if (!im_cancelled(&err)) wand_err(wand, "Cannot rotate", &err);
    goto done;
  }
  if (im_cancelled(&err)) goto done;
  finish_wand(out, &wand, output, format, quality, &err);
done:
  if (bg) bg = DestroyPixelWand(bg);
  if (wand) wand = DestroyMagickWand(wand);
  free(path); free(output); free(format); free(background);
  if (err) reply_fail_take(out, err);
  return 0;
}

/* ---- dispatch ---- */

int op_image(const char *action, const Json *j, Sb *out) {
  im_init();
  if (!strcmp(action, "identify")) return image_identify(j, out);
  if (!strcmp(action, "convert")) return image_convert(j, out);
  if (!strcmp(action, "resize")) return image_resize(j, out);
  if (!strcmp(action, "crop")) return image_crop(j, out);
  if (!strcmp(action, "rotate")) return image_rotate(j, out);
  reply_fail(out, "Unknown image action: %s", action);
  return 0;
}
