/* Image operations over ImageMagick's MagickWand. FFmpeg decodes the input to
 * RGBA and encodes the result, since the bundled ImageMagick has no delegates
 * and so reads and writes only its own formats. */
#include "shim.h"

#include <MagickWand/MagickWand.h>

static int g_im_ready = 0;

static void im_init(void) {
  if (g_im_ready) return;
  MagickWandGenesis();
  g_im_ready = 1;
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
  MagickWand *w = NewMagickWand();
  if (!w) {
    em_image_free(&pixels);
    em_set_err(err, "Out of memory.");
    return NULL;
  }
  if (!MagickConstituteImage(w, (size_t)pixels.width, (size_t)pixels.height,
                             "RGBA", CharPixel, pixels.rgba)) {
    wand_err(w, "Cannot read the image pixels", err);
    w = DestroyMagickWand(w);
    em_image_free(&pixels);
    return NULL;
  }
  em_image_free(&pixels);
  return w;
}

static int export_wand(MagickWand *w, EmImage *out, char **err) {
  memset(out, 0, sizeof(*out));
  size_t cw = MagickGetImageWidth(w);
  size_t ch = MagickGetImageHeight(w);
  if (cw == 0 || ch == 0 || cw > 50000 || ch > 50000) {
    em_set_err(err, "The image is empty or too large.");
    return -1;
  }
  uint8_t *rgba = (uint8_t *)malloc(cw * ch * 4);
  if (!rgba) {
    em_set_err(err, "Out of memory.");
    return -1;
  }
  if (!MagickExportImagePixels(w, 0, 0, cw, ch, "RGBA", CharPixel, rgba)) {
    wand_err(w, "Cannot export the image pixels", err);
    free(rgba);
    return -1;
  }
  out->rgba = rgba;
  out->width = (int)cw;
  out->height = (int)ch;
  return 0;
}

static int encode_result(const char *output, const char *format, int quality,
                         EmImage *img, char **err) {
  const char *f = format && *format ? format : em_extension(output);
  if (quality <= 0) quality = 90;
  int r = em_encode_image(output, f, quality, img->rgba, img->width, img->height,
                          err);
  em_image_free(img);
  return r;
}

static void image_result(Sb *out, const char *output, int width, int height) {
  Sb res;
  sb_init(&res);
  sb_puts(&res, "{\"output\":");
  sb_json_str(&res, output);
  sb_printf(&res, ",\"width\":%d,\"height\":%d,\"files\":[", width, height);
  sb_json_str(&res, output);
  sb_puts(&res, "]}");
  if (res.fail) {
    reply_fail(out, "Out of memory.");
  } else {
    reply_ok_begin(out);
    sb_putn(out, res.p, res.len);
    reply_ok_end(out);
  }
  sb_free(&res);
}

static int encode_and_reply(Sb *out, const char *output, const char *format,
                            int quality, EmImage *img) {
  char *err = NULL;
  int w = img->width, h = img->height;
  if (encode_result(output, format, quality, img, &err) != 0) {
    reply_fail_take(out, err ? err : em_strdup("Cannot encode the image."));
    return 0;
  }
  image_result(out, output, w, h);
  return 0;
}

static GravityType gravity_of(const char *g) {
  if (!g || !*g) return UndefinedGravity;
  if (em_ci_eq(g, "northwest")) return NorthWestGravity;
  if (em_ci_eq(g, "north")) return NorthGravity;
  if (em_ci_eq(g, "northeast")) return NorthEastGravity;
  if (em_ci_eq(g, "west")) return WestGravity;
  if (em_ci_eq(g, "center")) return CenterGravity;
  if (em_ci_eq(g, "east")) return EastGravity;
  if (em_ci_eq(g, "southwest")) return SouthWestGravity;
  if (em_ci_eq(g, "south")) return SouthGravity;
  if (em_ci_eq(g, "southeast")) return SouthEastGravity;
  return UndefinedGravity;
}

static void gravity_offsets(GravityType g, int slack_w, int slack_h, int *x,
                            int *y) {
  /* horizontal */
  switch (g) {
    case WestGravity:
    case NorthWestGravity:
    case SouthWestGravity:
      *x = 0;
      break;
    case EastGravity:
    case NorthEastGravity:
    case SouthEastGravity:
      *x = slack_w;
      break;
    default:
      *x = slack_w / 2;
  }
  /* vertical */
  switch (g) {
    case NorthGravity:
    case NorthWestGravity:
    case NorthEastGravity:
      *y = 0;
      break;
    case SouthGravity:
    case SouthWestGravity:
    case SouthEastGravity:
      *y = slack_h;
      break;
    default:
      *y = slack_h / 2;
  }
}

static void fit_inside(int sw, int sh, int mw, int mh, int *dw, int *dh) {
  double w = sw, h = sh;
  if (mw > 0 && (mh <= 0 || w * mh > h * mw)) {
    double s = (double)mw / w;
    w = mw;
    h = h * s;
  } else if (mh > 0) {
    double s = (double)mh / h;
    h = mh;
    w = w * s;
  }
  *dw = (int)lround(w);
  *dh = (int)lround(h);
  if (*dw < 1) *dw = 1;
  if (*dh < 1) *dh = 1;
}

static void fit_outside(int sw, int sh, int mw, int mh, int *dw, int *dh) {
  double w = sw, h = sh;
  if (mw > 0 && mh > 0) {
    if (w * mh < h * mw) {
      double s = (double)mw / w;
      w = mw;
      h = h * s;
    } else {
      double s = (double)mh / h;
      h = mh;
      w = w * s;
    }
  } else {
    fit_inside(sw, sh, mw, mh, dw, dh);
    return;
  }
  *dw = (int)ceil(w);
  *dh = (int)ceil(h);
  if (*dw < 1) *dw = 1;
  if (*dh < 1) *dh = 1;
}

/* ---- identify ---- */

static int image_identify(const Json *j, Sb *out) {
  char *path = NULL;
  if (json_get_str(j, j->root, "path", &path) != 0 || !path) {
    reply_fail(out, "image.identify needs a path.");
    return 0;
  }
  char *err = NULL;
  EmImage img;
  if (em_decode_image(path, &img, &err) != 0) {
    free(path);
    reply_fail_take(out, err);
    return 0;
  }
  int alpha = 0;
  size_t n = (size_t)img.width * (size_t)img.height;
  for (size_t i = 0; i < n && !alpha; i++) {
    if (img.rgba[i * 4 + 3] != 255) alpha = 1;
  }
  char fmt[64];
  const char *ext = em_extension(path);
  size_t k = 0;
  for (; ext[k] && k + 1 < sizeof(fmt); k++) {
    fmt[k] = (char)toupper((unsigned char)ext[k]);
  }
  fmt[k] = '\0';
  Sb res;
  sb_init(&res);
  sb_puts(&res, "{\"format\":");
  sb_json_str(&res, fmt[0] ? fmt : "image");
  sb_printf(&res,
            ",\"width\":%d,\"height\":%d,\"alpha\":%s,\"colorspace\":\"sRGB\","
            "\"depth\":8}",
            img.width, img.height, alpha ? "true" : "false");
  em_image_free(&img);
  free(path);
  if (res.fail) {
    reply_fail(out, "Out of memory.");
  } else {
    reply_ok_begin(out);
    sb_putn(out, res.p, res.len);
    reply_ok_end(out);
  }
  sb_free(&res);
  return 0;
}

/* ---- convert ---- */

static int image_convert(const Json *j, Sb *out) {
  char *path = NULL, *output = NULL, *format = NULL;
  if (json_get_str(j, j->root, "path", &path) != 0 || !path ||
      json_get_str(j, j->root, "output", &output) != 0 || !output) {
    reply_fail(out, "image.convert needs path and output.");
    free(path);
    free(output);
    return 0;
  }
  json_get_str(j, j->root, "format", &format);
  int quality = json_int(j, json_get(j, j->root, "quality"), 90);
  char *err = NULL;
  EmImage img;
  if (em_decode_image(path, &img, &err) != 0) {
    free(path);
    free(output);
    free(format);
    reply_fail_take(out, err);
    return 0;
  }
  int r = encode_and_reply(out, output, format, quality, &img);
  free(path);
  free(output);
  free(format);
  return r;
}

/* ---- resize ---- */

static int image_resize(const Json *j, Sb *out) {
  char *path = NULL, *output = NULL, *format = NULL, *fit = NULL,
       *background = NULL;
  int mw = json_int(j, json_get(j, j->root, "width"), 0);
  int mh = json_int(j, json_get(j, j->root, "height"), 0);
  if (json_get_str(j, j->root, "path", &path) != 0 || !path ||
      json_get_str(j, j->root, "output", &output) != 0 || !output ||
      (mw <= 0 && mh <= 0)) {
    reply_fail(out, "image.resize needs path, output and width or height.");
    free(path);
    free(output);
    return 0;
  }
  json_get_str(j, j->root, "format", &format);
  json_get_str(j, j->root, "fit", &fit);
  json_get_str(j, j->root, "background", &background);
  int quality = json_int(j, json_get(j, j->root, "quality"), 90);
  char *err = NULL;
  MagickWand *wand = load_wand(path, &err);
  if (!wand) {
    free(path);
    free(output);
    free(format);
    free(fit);
    free(background);
    reply_fail_take(out, err);
    return 0;
  }
  int sw = (int)MagickGetImageWidth(wand);
  int sh = (int)MagickGetImageHeight(wand);
  int dw = sw, dh = sh;
  int contained = 0;
  if (fit && em_ci_eq(fit, "fill")) {
    dw = mw > 0 ? mw : sw;
    dh = mh > 0 ? mh : sh;
  } else if (fit && em_ci_eq(fit, "outside")) {
    fit_outside(sw, sh, mw, mh, &dw, &dh);
  } else {
    fit_inside(sw, sh, mw, mh, &dw, &dh);
    if (fit && em_ci_eq(fit, "contain") && mw > 0 && mh > 0) contained = 1;
  }
  if (dw < 1) dw = 1;
  if (dh < 1) dh = 1;
  if (!MagickResizeImage(wand, (size_t)dw, (size_t)dh, LanczosFilter)) {
    wand_err(wand, "Cannot resize", &err);
    wand = DestroyMagickWand(wand);
    goto fail;
  }
  if (contained) {
    PixelWand *bg = NewPixelWand();
    PixelSetColor(bg, background && *background ? background : "none");
    MagickSetImageBackgroundColor(wand, bg);
    bg = DestroyPixelWand(bg);
    ssize_t ox = (ssize_t)((mw - dw) / 2);
    ssize_t oy = (ssize_t)((mh - dh) / 2);
    if (!MagickExtentImage(wand, (size_t)mw, (size_t)mh, ox, oy)) {
      wand_err(wand, "Cannot pad to the requested size", &err);
      wand = DestroyMagickWand(wand);
      goto fail;
    }
  }
  {
    EmImage img;
    if (export_wand(wand, &img, &err) != 0) {
      wand = DestroyMagickWand(wand);
      goto fail;
    }
    wand = DestroyMagickWand(wand);
    int r = encode_and_reply(out, output, format, quality, &img);
    free(path);
    free(output);
    free(format);
    free(fit);
    free(background);
    return r;
  }

fail:
  free(path);
  free(output);
  free(format);
  free(fit);
  free(background);
  reply_fail_take(out, err ? err : em_strdup("The resize failed."));
  return 0;
}

/* ---- crop ---- */

static int image_crop(const Json *j, Sb *out) {
  char *path = NULL, *output = NULL, *format = NULL, *gravity = NULL;
  int w = json_int(j, json_get(j, j->root, "width"), 0);
  int h = json_int(j, json_get(j, j->root, "height"), 0);
  if (json_get_str(j, j->root, "path", &path) != 0 || !path ||
      json_get_str(j, j->root, "output", &output) != 0 || !output || w <= 0 ||
      h <= 0) {
    reply_fail(out, "image.crop needs path, output, width and height.");
    free(path);
    free(output);
    return 0;
  }
  json_get_str(j, j->root, "format", &format);
  json_get_str(j, j->root, "gravity", &gravity);
  int quality = json_int(j, json_get(j, j->root, "quality"), 90);
  char *err = NULL;
  MagickWand *wand = load_wand(path, &err);
  if (!wand) {
    free(path);
    free(output);
    free(format);
    free(gravity);
    reply_fail_take(out, err);
    return 0;
  }
  int sw = (int)MagickGetImageWidth(wand);
  int sh = (int)MagickGetImageHeight(wand);
  if (w > sw) w = sw;
  if (h > sh) h = sh;
  int gx = 0, gy = 0;
  gravity_offsets(gravity_of(gravity), sw - w, sh - h, &gx, &gy);
  int x = json_int(j, json_get(j, j->root, "x"), gx);
  int y = json_int(j, json_get(j, j->root, "y"), gy);
  if (x < 0) x = 0;
  if (y < 0) y = 0;
  if (x > sw - w) x = sw - w;
  if (y > sh - h) y = sh - h;
  if (!MagickCropImage(wand, (size_t)w, (size_t)h, (ssize_t)x, (ssize_t)y)) {
    wand_err(wand, "Cannot crop", &err);
    wand = DestroyMagickWand(wand);
    free(path);
    free(output);
    free(format);
    free(gravity);
    reply_fail_take(out, err);
    return 0;
  }
  EmImage img;
  if (export_wand(wand, &img, &err) != 0) {
    wand = DestroyMagickWand(wand);
    free(path);
    free(output);
    free(format);
    free(gravity);
    reply_fail_take(out, err);
    return 0;
  }
  wand = DestroyMagickWand(wand);
  int r = encode_and_reply(out, output, format, quality, &img);
  free(path);
  free(output);
  free(format);
  free(gravity);
  return r;
}

/* ---- rotate ---- */

static int image_rotate(const Json *j, Sb *out) {
  char *path = NULL, *output = NULL, *format = NULL, *background = NULL;
  if (json_get_str(j, j->root, "path", &path) != 0 || !path ||
      json_get_str(j, j->root, "output", &output) != 0 || !output) {
    reply_fail(out, "image.rotate needs path and output.");
    free(path);
    free(output);
    return 0;
  }
  double degrees = json_double(j, json_get(j, j->root, "degrees"), 0);
  json_get_str(j, j->root, "format", &format);
  json_get_str(j, j->root, "background", &background);
  int quality = json_int(j, json_get(j, j->root, "quality"), 90);
  char *err = NULL;
  MagickWand *wand = load_wand(path, &err);
  if (!wand) {
    free(path);
    free(output);
    free(format);
    free(background);
    reply_fail_take(out, err);
    return 0;
  }
  PixelWand *bg = NewPixelWand();
  PixelSetColor(bg, background && *background ? background : "none");
  if (!MagickRotateImage(wand, bg, degrees)) {
    wand_err(wand, "Cannot rotate", &err);
    bg = DestroyPixelWand(bg);
    wand = DestroyMagickWand(wand);
    free(path);
    free(output);
    free(format);
    free(background);
    reply_fail_take(out, err);
    return 0;
  }
  bg = DestroyPixelWand(bg);
  EmImage img;
  if (export_wand(wand, &img, &err) != 0) {
    wand = DestroyMagickWand(wand);
    free(path);
    free(output);
    free(format);
    free(background);
    reply_fail_take(out, err);
    return 0;
  }
  wand = DestroyMagickWand(wand);
  int r = encode_and_reply(out, output, format, quality, &img);
  free(path);
  free(output);
  free(format);
  free(background);
  return r;
}

/* ---- composite ---- */

static int image_composite(const Json *j, Sb *out) {
  char *path = NULL, *overlay = NULL, *output = NULL, *format = NULL,
       *gravity = NULL;
  if (json_get_str(j, j->root, "path", &path) != 0 || !path ||
      json_get_str(j, j->root, "overlay", &overlay) != 0 || !overlay ||
      json_get_str(j, j->root, "output", &output) != 0 || !output) {
    reply_fail(out, "image.composite needs path, overlay and output.");
    free(path);
    free(overlay);
    free(output);
    return 0;
  }
  json_get_str(j, j->root, "format", &format);
  json_get_str(j, j->root, "gravity", &gravity);
  int quality = json_int(j, json_get(j, j->root, "quality"), 90);
  char *err = NULL;
  MagickWand *base = load_wand(path, &err);
  if (!base) {
    free(path);
    free(overlay);
    free(output);
    free(format);
    free(gravity);
    reply_fail_take(out, err);
    return 0;
  }
  MagickWand *top = load_wand(overlay, &err);
  if (!top) {
    base = DestroyMagickWand(base);
    free(path);
    free(overlay);
    free(output);
    free(format);
    free(gravity);
    reply_fail_take(out, err);
    return 0;
  }
  int x = json_int(j, json_get(j, j->root, "x"), 0);
  int y = json_int(j, json_get(j, j->root, "y"), 0);
  int has_xy = json_get(j, j->root, "x") >= 0 ||
               json_get(j, j->root, "y") >= 0;
  MagickBooleanType ok;
  if (has_xy) {
    ok = MagickCompositeImage(base, top, OverCompositeOp, MagickTrue, x, y);
  } else {
    GravityType g = gravity_of(gravity);
    if (g == UndefinedGravity) g = CenterGravity;
    ok = MagickCompositeImageGravity(base, top, OverCompositeOp, g);
  }
  top = DestroyMagickWand(top);
  if (!ok) {
    wand_err(base, "Cannot composite", &err);
    base = DestroyMagickWand(base);
    free(path);
    free(overlay);
    free(output);
    free(format);
    free(gravity);
    reply_fail_take(out, err);
    return 0;
  }
  EmImage img;
  if (export_wand(base, &img, &err) != 0) {
    base = DestroyMagickWand(base);
    free(path);
    free(overlay);
    free(output);
    free(format);
    free(gravity);
    reply_fail_take(out, err);
    return 0;
  }
  base = DestroyMagickWand(base);
  int r = encode_and_reply(out, output, format, quality, &img);
  free(path);
  free(overlay);
  free(output);
  free(format);
  free(gravity);
  return r;
}

/* ---- montage ---- */

static int image_montage(const Json *j, Sb *out) {
  int arr = json_get(j, j->root, "inputs");
  int n = json_array_len(j, arr);
  char *output = NULL, *format = NULL, *background = NULL;
  if (n <= 0 || json_get_str(j, j->root, "output", &output) != 0 || !output) {
    reply_fail(out, "image.montage needs inputs and output.");
    free(output);
    return 0;
  }
  json_get_str(j, j->root, "format", &format);
  json_get_str(j, j->root, "background", &background);
  int quality = json_int(j, json_get(j, j->root, "quality"), 90);
  int columns = json_int(j, json_get(j, j->root, "columns"), 0);
  int cell_w = json_int(j, json_get(j, j->root, "width"), 0);
  int cell_h = json_int(j, json_get(j, j->root, "height"), 0);
  if (columns <= 0) {
    columns = (int)ceil(sqrt((double)n));
  }
  if (columns > n) columns = n;
  int rows = (n + columns - 1) / columns;
  char *err = NULL;
  EmImage *tiles = (EmImage *)calloc((size_t)n, sizeof(EmImage));
  if (!tiles) {
    free(output);
    free(format);
    free(background);
    reply_fail(out, "Out of memory.");
    return 0;
  }
  int got = 0;
  int max_w = 0, max_h = 0;
  for (int i = 0; i < n; i++) {
    int tok = json_array_at(j, arr, i);
    char *path = NULL;
    if (json_string_dup(j, tok, &path) != 0 || !path) continue;
    if (em_decode_image(path, &tiles[got], &err) != 0) {
      free(path);
      break;
    }
    if (tiles[got].width > max_w) max_w = tiles[got].width;
    if (tiles[got].height > max_h) max_h = tiles[got].height;
    got++;
    free(path);
  }
  if (err || got == 0) {
    if (!err) em_set_err(&err, "No images could be read.");
    for (int i = 0; i < got; i++) em_image_free(&tiles[i]);
    free(tiles);
    free(output);
    free(format);
    free(background);
    reply_fail_take(out, err);
    return 0;
  }
  if (cell_w <= 0) cell_w = max_w;
  if (cell_h <= 0) cell_h = max_h;
  MagickWand *canvas = NewMagickWand();
  PixelWand *bg = NewPixelWand();
  PixelSetColor(bg, background && *background ? background : "none");
  if (!canvas ||
      !MagickNewImage(canvas, (size_t)(columns * cell_w),
                      (size_t)(rows * cell_h), bg)) {
    if (canvas) wand_err(canvas, "Cannot create the montage", &err);
    else em_set_err(&err, "Out of memory.");
    if (canvas) canvas = DestroyMagickWand(canvas);
    bg = DestroyPixelWand(bg);
    for (int i = 0; i < got; i++) em_image_free(&tiles[i]);
    free(tiles);
    free(output);
    free(format);
    free(background);
    reply_fail_take(out, err);
    return 0;
  }
  bg = DestroyPixelWand(bg);
  int failed = 0;
  for (int i = 0; i < got && !failed; i++) {
    MagickWand *tile = NewMagickWand();
    if (!tile ||
        !MagickConstituteImage(tile, (size_t)tiles[i].width,
                               (size_t)tiles[i].height, "RGBA", CharPixel,
                               tiles[i].rgba)) {
      if (tile) {
        wand_err(tile, "Cannot build a tile", &err);
        tile = DestroyMagickWand(tile);
      } else {
        em_set_err(&err, "Out of memory.");
      }
      failed = 1;
      break;
    }
    em_image_free(&tiles[i]);
    int dw, dh;
    size_t orig_w = MagickGetImageWidth(tile);
    size_t orig_h = MagickGetImageHeight(tile);
    fit_inside((int)orig_w, (int)orig_h, cell_w, cell_h, &dw, &dh);
    if (!MagickResizeImage(tile, (size_t)dw, (size_t)dh, LanczosFilter)) {
      wand_err(tile, "Cannot resize a tile", &err);
      tile = DestroyMagickWand(tile);
      failed = 1;
      break;
    }
    int col = i % columns;
    int row = i / columns;
    ssize_t x = (ssize_t)(col * cell_w + (cell_w - dw) / 2);
    ssize_t y = (ssize_t)(row * cell_h + (cell_h - dh) / 2);
    if (!MagickCompositeImage(canvas, tile, OverCompositeOp, MagickTrue, x,
                              y)) {
      wand_err(canvas, "Cannot place a tile", &err);
      tile = DestroyMagickWand(tile);
      failed = 1;
      break;
    }
    tile = DestroyMagickWand(tile);
  }
  for (int i = 0; i < got; i++) em_image_free(&tiles[i]);
  free(tiles);
  if (failed) {
    canvas = DestroyMagickWand(canvas);
    free(output);
    free(format);
    free(background);
    reply_fail_take(out, err ? err : em_strdup("The montage failed."));
    return 0;
  }
  EmImage img;
  if (export_wand(canvas, &img, &err) != 0) {
    canvas = DestroyMagickWand(canvas);
    free(output);
    free(format);
    free(background);
    reply_fail_take(out, err);
    return 0;
  }
  canvas = DestroyMagickWand(canvas);
  int r = encode_and_reply(out, output, format, quality, &img);
  free(output);
  free(format);
  free(background);
  return r;
}

/* ---- strip ---- */

static int image_strip(const Json *j, Sb *out) {
  char *path = NULL, *output = NULL, *format = NULL;
  if (json_get_str(j, j->root, "path", &path) != 0 || !path ||
      json_get_str(j, j->root, "output", &output) != 0 || !output) {
    reply_fail(out, "image.strip needs path and output.");
    free(path);
    free(output);
    return 0;
  }
  json_get_str(j, j->root, "format", &format);
  int quality = json_int(j, json_get(j, j->root, "quality"), 90);
  char *err = NULL;
  MagickWand *wand = load_wand(path, &err);
  if (!wand) {
    free(path);
    free(output);
    free(format);
    reply_fail_take(out, err);
    return 0;
  }
  if (!MagickStripImage(wand)) {
    wand_err(wand, "Cannot strip", &err);
    wand = DestroyMagickWand(wand);
    free(path);
    free(output);
    free(format);
    reply_fail_take(out, err);
    return 0;
  }
  EmImage img;
  if (export_wand(wand, &img, &err) != 0) {
    wand = DestroyMagickWand(wand);
    free(path);
    free(output);
    free(format);
    reply_fail_take(out, err);
    return 0;
  }
  wand = DestroyMagickWand(wand);
  int r = encode_and_reply(out, output, format, quality, &img);
  free(path);
  free(output);
  free(format);
  return r;
}

/* ---- dispatch ---- */

int op_image(const char *action, const Json *j, Sb *out) {
  im_init();
  if (!strcmp(action, "identify")) return image_identify(j, out);
  if (!strcmp(action, "convert")) return image_convert(j, out);
  if (!strcmp(action, "resize")) return image_resize(j, out);
  if (!strcmp(action, "crop")) return image_crop(j, out);
  if (!strcmp(action, "rotate")) return image_rotate(j, out);
  if (!strcmp(action, "composite")) return image_composite(j, out);
  if (!strcmp(action, "montage")) return image_montage(j, out);
  if (!strcmp(action, "strip")) return image_strip(j, out);
  reply_fail(out, "Unknown image action: %s", action);
  return 0;
}
