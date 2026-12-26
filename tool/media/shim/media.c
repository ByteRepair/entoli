/* FFmpeg operations: image decode/encode (shared with the PDF and image ops),
 * probe, convert and thumbnail. */
#include "shim.h"

#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/audio_fifo.h>
#include <libavutil/channel_layout.h>
#include <libavutil/error.h>
#include <libavutil/frame.h>
#include <libavutil/opt.h>
#include <libswresample/swresample.h>
#include <libswscale/swscale.h>

/* Error exits inside a function whose cleanup label is done. FAIL/FFL are
 * for a local `char *err`, FAILP/FF for an `err` out-parameter. */
#define FAIL(...) do { em_set_err(&err, __VA_ARGS__); goto done; } while (0)
#define FAILP(...) do { em_set_err(err, __VA_ARGS__); goto done; } while (0)
#define OOM() FAILP("Out of memory.")
#define FF(expr, msg) \
  do { int r_ = (expr); if (r_ < 0) { ff_set_err(err, r_, msg); goto done; } } while (0)
#define FFL(expr, msg) \
  do { int r_ = (expr); if (r_ < 0) { ff_set_err(&err, r_, msg); goto done; } } while (0)
static int g_media_ready = 0;

static void media_init(void) {
  if (g_media_ready) return;
  av_log_set_level(AV_LOG_ERROR);
  g_media_ready = 1;
}

static void ff_set_err(char **err, int code, const char *fmt, ...) {
  if (!err || *err) return;
  char msg[512], buf[128];
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(msg, sizeof(msg), fmt, ap);
  va_end(ap);
  buf[0] = '\0';
  if (code < 0) av_strerror(code, buf, sizeof(buf));
  if (buf[0]) em_set_err(err, "%s: %s", msg, buf);
  else em_set_err(err, "%s.", msg);
}

static int has_encoder(const char *name) {
  return name && *name && avcodec_find_encoder_by_name(name) != NULL;
}

/* ---- image formats ---- */

static const char *image_encoder_for(const char *fmt) {
  if (!fmt || !*fmt) return NULL;
  if (em_ci_eq(fmt, "png")) return "png";
  if (em_ci_eq(fmt, "jpeg") || em_ci_eq(fmt, "jpg")) return "mjpeg";
  if (em_ci_eq(fmt, "gif")) return "gif";
  if (em_ci_eq(fmt, "bmp")) return "bmp";
  if (em_ci_eq(fmt, "tiff") || em_ci_eq(fmt, "tif")) return "tiff";
  if (em_ci_eq(fmt, "webp")) return "libwebp";
  return NULL;
}

void em_image_free(EmImage *img) {
  if (!img) return;
  free(img->rgba);
  img->rgba = NULL;
  img->width = 0;
  img->height = 0;
}

void em_fit(int sw, int sh, int mw, int mh, int upscale, int *dw, int *dh) {
  double w = sw, h = sh;
  if (mw > 0 && (mh <= 0 || w * mh > h * mw)) {
    double s = (double)mw / w;
    if (upscale || s < 1.0) { w = mw; h = h * s; }
  } else if (mh > 0) {
    double s = (double)mh / h;
    if (upscale || s < 1.0) { h = mh; w = w * s; }
  }
  *dw = (int)lround(w);
  *dh = (int)lround(h);
  if (*dw < 1) *dw = 1;
  if (*dh < 1) *dh = 1;
}

/* ---- image decode ---- */

typedef struct {
  AVFormatContext *fmt;
  AVCodecContext *dec;
  AVPacket *pkt;
  AVFrame *frame;
} Decoder;

static void decoder_free(Decoder *d) {
  if (d->frame) av_frame_free(&d->frame);
  if (d->pkt) av_packet_free(&d->pkt);
  if (d->dec) avcodec_free_context(&d->dec);
  if (d->fmt) avformat_close_input(&d->fmt);
  memset(d, 0, sizeof(*d));
}

/* Opens the best video stream of path; `noun` names it in errors. */
static int decoder_open(const char *path, const char *noun, Decoder *d,
                        int *stream, char **err) {
  memset(d, 0, sizeof(*d));
  int ret = avformat_open_input(&d->fmt, path, NULL, NULL);
  if (ret < 0) { ff_set_err(err, ret, "Cannot open the %s", noun); return -1; }
  ret = avformat_find_stream_info(d->fmt, NULL);
  if (ret < 0) { ff_set_err(err, ret, "Cannot read the %s", noun); goto fail; }
  *stream = av_find_best_stream(d->fmt, AVMEDIA_TYPE_VIDEO, -1, -1, NULL, 0);
  if (*stream < 0) { em_set_err(err, "%s holds no %s stream.", path, noun); goto fail; }
  AVStream *st = d->fmt->streams[*stream];
  const AVCodec *codec = avcodec_find_decoder(st->codecpar->codec_id);
  if (!codec) { em_set_err(err, "No decoder for the %s.", noun); goto fail; }
  d->dec = avcodec_alloc_context3(codec);
  if (!d->dec) { em_set_err(err, "Out of memory."); goto fail; }
  avcodec_parameters_to_context(d->dec, st->codecpar);
  d->dec->thread_count = 1;
  if (avcodec_open2(d->dec, codec, NULL) < 0) {
    em_set_err(err, "Cannot open the %s decoder.", noun);
    goto fail;
  }
  d->pkt = av_packet_alloc();
  d->frame = av_frame_alloc();
  if (!d->pkt || !d->frame) { em_set_err(err, "Out of memory."); goto fail; }
  return 0;
fail:
  decoder_free(d);
  return -1;
}

static int frame_to_rgba(AVFrame *frame, int width, int height, uint8_t **out,
                         char **err) {
  SwsContext *sws = sws_getContext(frame->width, frame->height, frame->format,
                                   width, height, AV_PIX_FMT_RGBA,
                                   SWS_BILINEAR, NULL, NULL, NULL);
  if (!sws) { em_set_err(err, "Cannot convert the frame to RGBA."); return -1; }
  uint8_t *rgba = (uint8_t *)malloc((size_t)width * (size_t)height * 4);
  if (!rgba) {
    sws_freeContext(sws);
    em_set_err(err, "Out of memory.");
    return -1;
  }
  uint8_t *dst[4] = {rgba, NULL, NULL, NULL};
  int linesize[4] = {width * 4, 0, 0, 0};
  sws_scale(sws, (const uint8_t *const *)frame->data, frame->linesize, 0,
            frame->height, dst, linesize);
  sws_freeContext(sws);
  *out = rgba;
  return 0;
}

int em_decode_image(const char *path, EmImage *out, char **err) {
  media_init();
  memset(out, 0, sizeof(*out));
  Decoder d;
  int vidx = -1, got = 0;
  if (decoder_open(path, "image", &d, &vidx, err) != 0) return -1;
  while (!got && !em_cancelled()) {
    int ret = av_read_frame(d.fmt, d.pkt);
    if (ret == AVERROR_EOF) {
      avcodec_send_packet(d.dec, NULL);
    } else if (ret < 0) {
      ff_set_err(err, ret, "Cannot read the image");
      goto fail;
    } else if (d.pkt->stream_index == vidx) {
      ret = avcodec_send_packet(d.dec, d.pkt);
      av_packet_unref(d.pkt);
      if (ret < 0 && ret != AVERROR(EAGAIN)) {
        ff_set_err(err, ret, "Cannot decode the image");
        goto fail;
      }
    } else {
      av_packet_unref(d.pkt);
      continue;
    }
    for (;;) {
      ret = avcodec_receive_frame(d.dec, d.frame);
      if (ret == AVERROR(EAGAIN)) break;
      if (ret == AVERROR_EOF) {
        if (!got) { em_set_err(err, "The image has no decodable frame."); goto fail; }
        break;
      }
      if (ret < 0) {
        ff_set_err(err, ret, "Cannot decode the image");
        goto fail;
      }
      got = 1;
      out->width = d.frame->width;
      out->height = d.frame->height;
      if (frame_to_rgba(d.frame, out->width, out->height, &out->rgba, err) != 0) {
        em_image_free(out);
        goto fail;
      }
      av_frame_unref(d.frame);
      break;
    }
    if (ret == AVERROR_EOF && got) break;
  }
  if (em_cancelled()) { em_set_err(err, "Stopped."); goto fail; }
  decoder_free(&d);
  return 0;
fail:
  decoder_free(&d);
  em_image_free(out);
  return -1;
}

/* ---- image encode ---- */

/* The first of prefs the codec accepts, else its first listed format. */
static int pick_fmt(const int *listed, const int *prefs, int nprefs) {
  if (!listed) return prefs[0];
  for (int i = 0; i < nprefs; i++) {
    for (const int *p = listed; *p != -1; p++) {
      if (*p == prefs[i]) return prefs[i];
    }
  }
  return listed[0];
}

int em_encode_image(const char *path, const char *format, int quality,
                    const uint8_t *rgba, int width, int height, char **err) {
  media_init();
  if (width < 1 || height < 1) {
    em_set_err(err, "The image is empty.");
    return -1;
  }
  const char *fmt = (format && *format) ? format : em_extension(path);
  const char *enc_name = image_encoder_for(fmt);
  const AVCodec *codec = enc_name ? avcodec_find_encoder_by_name(enc_name) : NULL;
  if (!codec) {
    em_set_err(err, "No encoder for %s in this FFmpeg build.",
               fmt && *fmt ? fmt : "that format");
    return -1;
  }
  int ret;
  AVCodecContext *ctx = avcodec_alloc_context3(codec);
  AVFormatContext *oc = NULL;
  AVFrame *frame = NULL;
  AVPacket *pkt = NULL;
  SwsContext *sws = NULL;
  int out_open = 0, rc = -1;
  if (!ctx) { em_set_err(err, "Out of memory."); return -1; }
  ctx->width = width;
  ctx->height = height;
  ctx->time_base = (AVRational){1, 25};
  ctx->framerate = (AVRational){25, 1};
  const int prefs[] = {AV_PIX_FMT_RGBA, AV_PIX_FMT_YUVJ420P,
                       AV_PIX_FMT_YUV420P, AV_PIX_FMT_RGB24};
  ctx->pix_fmt = (enum AVPixelFormat)pick_fmt((const int *)codec->pix_fmts, prefs, 4);
  if (quality < 1) quality = 90;
  if (quality > 100) quality = 100;
  int qscale = 31 - (quality * 29 / 100);
  if (qscale < 2) qscale = 2;
  if (qscale > 31) qscale = 31;
  ctx->flags |= AV_CODEC_FLAG_QSCALE;
  ctx->global_quality = FF_QP2LAMBDA * qscale;
  FF(avcodec_open2(ctx, codec, NULL), "Cannot open the image encoder");
  ret = avformat_alloc_output_context2(&oc, NULL, "image2", path);
  if (ret < 0 || !oc) {
    ff_set_err(err, ret, "Cannot create the output image");
    goto done;
  }
  AVStream *st = avformat_new_stream(oc, NULL);
  if (!st) OOM();
  FF(avcodec_parameters_from_context(st->codecpar, ctx), "Cannot describe the image stream");
  st->time_base = ctx->time_base;
  if (em_ensure_parent(path, err) != 0) goto done;
  FF(avio_open(&oc->pb, path, AVIO_FLAG_WRITE), "Cannot write the image");
  out_open = 1;
  FF(avformat_write_header(oc, NULL), "Cannot write the image header");
  frame = av_frame_alloc();
  pkt = av_packet_alloc();
  if (!frame || !pkt) OOM();
  frame->format = ctx->pix_fmt;
  frame->width = width;
  frame->height = height;
  FF(av_frame_get_buffer(frame, 32), "Cannot allocate a frame");
  sws = sws_getContext(width, height, AV_PIX_FMT_RGBA, width, height,
                       ctx->pix_fmt, SWS_BILINEAR, NULL, NULL, NULL);
  if (!sws) FAILP("Cannot convert the image to the encoder's format.");
  const uint8_t *src[4] = {rgba, NULL, NULL, NULL};
  int src_stride[4] = {width * 4, 0, 0, 0};
  sws_scale(sws, src, src_stride, 0, height, frame->data, frame->linesize);
  frame->pts = 0;
  frame->quality = ctx->global_quality;
  FF(avcodec_send_frame(ctx, frame), "Cannot encode the image");
  ret = avcodec_send_frame(ctx, NULL);
  if (ret < 0 && ret != AVERROR_EOF) {
    ff_set_err(err, ret, "Cannot encode the image");
    goto done;
  }
  for (;;) {
    if (em_cancelled()) {
      em_set_err(err, "Stopped.");
      goto done;
    }
    ret = avcodec_receive_packet(ctx, pkt);
    if (ret == AVERROR(EAGAIN) || ret == AVERROR_EOF) break;
    if (ret < 0) {
      ff_set_err(err, ret, "Cannot encode the image");
      goto done;
    }
    pkt->stream_index = st->index;
    pkt->pts = pkt->dts = 0;
    pkt->duration = 1;
    ret = av_interleaved_write_frame(oc, pkt);
    av_packet_unref(pkt);
    if (ret < 0) {
      ff_set_err(err, ret, "Cannot write the image");
      goto done;
    }
  }
  if (em_cancelled()) {
    em_set_err(err, "Stopped.");
    goto done;
  }
  ret = av_write_trailer(oc);
  if (ret < 0) {
    ff_set_err(err, ret, "Cannot finish the image");
    goto done;
  }
  if (out_open) {
    ret = avio_closep(&oc->pb);
    out_open = 0;
    if (ret < 0) {
      ff_set_err(err, ret, "Cannot close the image");
      goto done;
    }
  }
  rc = 0;
done:
  if (pkt) av_packet_free(&pkt);
  if (frame) av_frame_free(&frame);
  if (sws) sws_freeContext(sws);
  if (oc) {
    if (out_open) avio_closep(&oc->pb);
    avformat_free_context(oc);
  }
  avcodec_free_context(&ctx);
  return rc;
}

/* ---- probe ---- */

static int media_probe(const Json *j, Sb *out) {
  char *path = NULL, *err = NULL;
  AVFormatContext *fmt = NULL;
  if (json_get_str(j->root, "path", &path) != 0 || !path) {
    err = em_strdup("media.probe needs a path.");
    goto done;
  }
  FFL(avformat_open_input(&fmt, path, NULL, NULL), "Cannot open the media");
  FFL(avformat_find_stream_info(fmt, NULL), "Cannot read the media");
  Sb res;
  sb_init(&res);
  sb_puts(&res, "{\"format\":");
  sb_json_str(&res, fmt->iformat && fmt->iformat->name ? fmt->iformat->name : "");
  double duration =
      fmt->duration != AV_NOPTS_VALUE ? (double)fmt->duration / AV_TIME_BASE : 0.0;
  sb_printf(&res, ",\"duration\":%.3f,\"bit_rate\":%lld,\"streams\":[", duration,
            (long long)fmt->bit_rate);
  int first = 1;
  for (unsigned i = 0; i < fmt->nb_streams; i++) {
    AVStream *st = fmt->streams[i];
    AVCodecParameters *par = st->codecpar;
    if (par->codec_type != AVMEDIA_TYPE_VIDEO &&
        par->codec_type != AVMEDIA_TYPE_AUDIO &&
        par->codec_type != AVMEDIA_TYPE_SUBTITLE)
      continue;
    const char *type = par->codec_type == AVMEDIA_TYPE_VIDEO   ? "video"
                       : par->codec_type == AVMEDIA_TYPE_AUDIO ? "audio"
                                                               : "subtitle";
    if (!first) sb_putc(&res, ',');
    first = 0;
    sb_printf(&res, "{\"index\":%u,\"type\":\"%s\",\"codec\":", i, type);
    sb_json_str(&res, avcodec_get_name(par->codec_id));
    if (par->codec_type == AVMEDIA_TYPE_VIDEO) {
      double fps = st->avg_frame_rate.num > 0 && st->avg_frame_rate.den > 0
                       ? av_q2d(st->avg_frame_rate)
                       : 0;
      sb_printf(&res, ",\"width\":%d,\"height\":%d,\"fps\":%.3f", par->width,
                par->height, fps);
    } else if (par->codec_type == AVMEDIA_TYPE_AUDIO) {
      sb_printf(&res, ",\"sample_rate\":%d,\"channels\":%d", par->sample_rate,
                par->ch_layout.nb_channels);
    }
    double sdur = st->duration != AV_NOPTS_VALUE && st->time_base.den
                      ? (double)st->duration * av_q2d(st->time_base)
                      : 0;
    sb_printf(&res, ",\"bit_rate\":%lld,\"duration\":%.3f}",
              (long long)par->bit_rate, sdur);
  }
  sb_puts(&res, "]}");
  reply_result(out, &res);
done:
  if (fmt) avformat_close_input(&fmt);
  free(path);
  if (err) reply_fail_take(out, err);
  return 0;
}

/* ---- transcode engine ---- */

typedef struct {
  AVCodecContext *ctx;
  AVStream *stream;
  int64_t next_pts;
  AVAudioFifo *fifo;
  int frame_size;
} OutStream;

typedef struct {
  const char *input;
  const char *output;
  const char *format;
  const char *video_codec;
  const char *audio_codec;
  int crf;
  int max_width;
  int max_height;
  double start;
  double duration;
  int no_audio;
  int no_video;
} TranscodeOptions;

static const char *pick_video_codec(const char *muxer, const char *requested) {
  if (requested && *requested) return requested;
  if (!muxer) return "mpeg4";
  if (em_ci_eq(muxer, "gif")) return "gif";
  if (em_ci_eq(muxer, "webm")) return has_encoder("libvpx-vp9") ? "libvpx-vp9" : "libvpx";
  if (has_encoder("h264_videotoolbox") &&
      (em_ci_eq(muxer, "mp4") || em_ci_eq(muxer, "mov") ||
       em_ci_eq(muxer, "matroska")))
    return "h264_videotoolbox";
  return "mpeg4";
}

static const char *pick_audio_codec(const char *muxer, const char *requested) {
  if (requested && *requested) return requested;
  if (!muxer) return "aac";
  if (em_ci_eq(muxer, "ogg") || em_ci_eq(muxer, "webm") || em_ci_eq(muxer, "opus"))
    return "opus";
  if (em_ci_eq(muxer, "flac")) return "flac";
  if (em_ci_eq(muxer, "wav") || em_ci_eq(muxer, "w64") || em_ci_eq(muxer, "aiff"))
    return "pcm_s16le";
  if (em_ci_eq(muxer, "avi")) return "mp2";
  if (em_ci_eq(muxer, "mp3")) return "libmp3lame";
  return "aac";
}

static int drain_encoder(AVFormatContext *oc, OutStream *os, char **err) {
  AVPacket *pkt = av_packet_alloc();
  if (!pkt) { em_set_err(err, "Out of memory."); return -1; }
  int failed = 0;
  for (;;) {
    int ret = avcodec_receive_packet(os->ctx, pkt);
    if (ret == AVERROR(EAGAIN) || ret == AVERROR_EOF) break;
    if (ret < 0) { ff_set_err(err, ret, "Cannot encode"); failed = 1; break; }
    if (pkt->duration == 0) pkt->duration = 1;
    pkt->stream_index = os->stream->index;
    av_packet_rescale_ts(pkt, os->ctx->time_base, os->stream->time_base);
    ret = av_interleaved_write_frame(oc, pkt);
    av_packet_unref(pkt);
    if (ret < 0) {
      ff_set_err(err, ret, "Cannot write an output packet");
      failed = 1;
      break;
    }
  }
  av_packet_free(&pkt);
  return failed ? -1 : 0;
}

static int send_frame(AVFormatContext *oc, OutStream *os, AVFrame *frame,
                      char **err) {
  if (os->ctx->flags & AV_CODEC_FLAG_QSCALE)
    frame->quality = os->ctx->global_quality;
  int ret = avcodec_send_frame(os->ctx, frame);
  if (ret < 0) { ff_set_err(err, ret, "Cannot encode a frame"); return -1; }
  return drain_encoder(oc, os, err);
}

/* Audio encoders with a fixed frame size (AAC's 1024 samples) refuse any
 * other size, so resampled audio goes through a FIFO and leaves in whole
 * frames. The final partial frame is padded with silence. */
static AVFrame *new_audio_frame(OutStream *os, int samples) {
  AVFrame *f = av_frame_alloc();
  if (!f) return NULL;
  f->format = os->ctx->sample_fmt;
  f->sample_rate = os->ctx->sample_rate;
  av_channel_layout_copy(&f->ch_layout, &os->ctx->ch_layout);
  f->nb_samples = samples;
  if (av_frame_get_buffer(f, 0) < 0) { av_frame_free(&f); return NULL; }
  return f;
}

static int send_audio(AVFormatContext *oc, OutStream *os, AVFrame *f,
                      char **err) {
  f->pts = os->next_pts;
  os->next_pts += f->nb_samples;
  return send_frame(oc, os, f, err);
}

static int pump_audio(AVFormatContext *oc, OutStream *os, char **err) {
  while (av_audio_fifo_size(os->fifo) >= os->frame_size) {
    AVFrame *f = new_audio_frame(os, os->frame_size);
    if (!f) { em_set_err(err, "Out of memory."); return -1; }
    av_audio_fifo_read(os->fifo, (void **)f->extended_data, os->frame_size);
    int r = send_audio(oc, os, f, err);
    av_frame_free(&f);
    if (r != 0) return -1;
  }
  return 0;
}

static int push_audio(AVFormatContext *oc, OutStream *os, uint8_t **data,
                      int samples, char **err) {
  if (av_audio_fifo_write(os->fifo, (void **)data, samples) < samples) {
    em_set_err(err, "Out of memory.");
    return -1;
  }
  return pump_audio(oc, os, err);
}

static int flush_audio(AVFormatContext *oc, OutStream *os, char **err) {
  if (pump_audio(oc, os, err) != 0) return -1;
  int remain = av_audio_fifo_size(os->fifo);
  if (remain <= 0) return 0;
  AVFrame *f = new_audio_frame(os, os->frame_size);
  if (!f) { em_set_err(err, "Out of memory."); return -1; }
  av_audio_fifo_read(os->fifo, (void **)f->extended_data, remain);
  av_samples_set_silence(f->extended_data, remain, os->frame_size - remain,
                         os->ctx->ch_layout.nb_channels, os->ctx->sample_fmt);
  int r = send_audio(oc, os, f, err);
  av_frame_free(&f);
  return r;
}

/* Resample one frame (or the resampler's tail when frame is NULL) and push
 * it through the FIFO. */
static int resample_audio(AVFormatContext *oc, OutStream *os, SwrContext *swr,
                          AVFrame *frame, int out_samples, int *produced,
                          char **err) {
  AVFrame *af = new_audio_frame(os, out_samples);
  if (!af) { em_set_err(err, "Out of memory."); return -1; }
  int conv = swr_convert(swr, af->extended_data, out_samples,
                         frame ? (const uint8_t **)frame->extended_data : NULL,
                         frame ? frame->nb_samples : 0);
  if (produced) *produced = conv > 0 ? conv : 0;
  int r = 0;
  if (conv < 0) {
    ff_set_err(err, conv, "Cannot resample the audio");
    r = -1;
  } else if (conv > 0) {
    af->nb_samples = conv;
    r = push_audio(oc, os, af->extended_data, conv, err);
  }
  av_frame_free(&af);
  return r;
}

static AVCodecContext *open_decoder(AVCodecParameters *par, const char *what,
                                    char **err) {
  const AVCodec *dec = avcodec_find_decoder(par->codec_id);
  if (!dec) {
    em_set_err(err, "No decoder for the input %s (%s).", what,
               avcodec_get_name(par->codec_id));
    return NULL;
  }
  AVCodecContext *ctx = avcodec_alloc_context3(dec);
  if (!ctx) { em_set_err(err, "Out of memory."); return NULL; }
  avcodec_parameters_to_context(ctx, par);
  if (avcodec_open2(ctx, dec, NULL) < 0) {
    avcodec_free_context(&ctx);
    em_set_err(err, "Cannot open the %s decoder.", what);
    return NULL;
  }
  return ctx;
}

static AVStream *add_stream(AVFormatContext *oc, AVCodecContext *ctx,
                            const char *what, char **err) {
  AVStream *st = avformat_new_stream(oc, NULL);
  if (!st) { em_set_err(err, "Out of memory."); return NULL; }
  int ret = avcodec_parameters_from_context(st->codecpar, ctx);
  if (ret < 0) {
    em_set_err(err, "Cannot describe the %s stream (error %d).", what, ret);
    return NULL;
  }
  st->time_base = ctx->time_base;
  return st;
}

static int transcode(const TranscodeOptions *o, const char **used_video,
                     const char **used_audio, char **err) {
  media_init();
  AVFormatContext *in = NULL, *oc = NULL;
  AVCodecContext *vc = NULL, *ac = NULL, *vdec = NULL, *adec = NULL;
  OutStream vout, aout;
  memset(&vout, 0, sizeof(vout));
  memset(&aout, 0, sizeof(aout));
  AVPacket *pkt = NULL;
  AVFrame *frame = NULL, *scaled = NULL;
  SwsContext *sws = NULL;
  SwrContext *swr = NULL;
  int out_open = 0, header_written = 0, failed = 0, cancelled = 0, exit_code = 0;
  if (used_video) *used_video = NULL;
  if (used_audio) *used_audio = NULL;
  FF(avformat_open_input(&in, o->input, NULL, NULL), "Cannot open the input");
  FF(avformat_find_stream_info(in, NULL), "Cannot read the input");
  int vidx = av_find_best_stream(in, AVMEDIA_TYPE_VIDEO, -1, -1, NULL, 0);
  int aidx = av_find_best_stream(in, AVMEDIA_TYPE_AUDIO, -1, -1, NULL, 0);
  int any_video = vidx >= 0 && !o->no_video;
  int any_audio = aidx >= 0 && !o->no_audio;
  if (!any_video && !any_audio)
    FAILP("There is no audio or video stream to convert.");
  AVStream *vstr = vidx >= 0 ? in->streams[vidx] : NULL;
  AVStream *astr = aidx >= 0 ? in->streams[aidx] : NULL;
  int vw = 0, vh = 0, rate = 0, channels = 0;
  double first_fps = 0;
  if (vstr) {
    vw = vstr->codecpar->width;
    vh = vstr->codecpar->height;
    if (vstr->avg_frame_rate.num > 0 && vstr->avg_frame_rate.den > 0)
      first_fps = av_q2d(vstr->avg_frame_rate);
  }
  if (astr) {
    rate = astr->codecpar->sample_rate;
    channels = astr->codecpar->ch_layout.nb_channels;
  }
  int rc = avformat_alloc_output_context2(&oc, NULL, o->format, o->output);
  if (rc < 0 || !oc) {
    ff_set_err(err, rc, "Unknown output format");
    goto done;
  }
  const char *muxer = oc->oformat->name;
  /* Video encoder. */
  if (any_video) {
    const char *name = pick_video_codec(muxer, o->video_codec);
    const AVCodec *codec = avcodec_find_encoder_by_name(name);
    if (!codec) FAILP("No video encoder named '%s' in this FFmpeg build.", name);
    vc = avcodec_alloc_context3(codec);
    if (!vc) OOM();
    if (codec->capabilities & AV_CODEC_CAP_EXPERIMENTAL)
      vc->strict_std_compliance = FF_COMPLIANCE_EXPERIMENTAL;
    int dw = vw > 0 ? vw : 640, dh = vh > 0 ? vh : 360;
    if (o->max_width > 0 || o->max_height > 0)
      em_fit(dw, dh, o->max_width, o->max_height, 0, &dw, &dh);
    const int vprefs[] = {AV_PIX_FMT_YUV420P, AV_PIX_FMT_YUVJ420P,
                          AV_PIX_FMT_RGB8, AV_PIX_FMT_RGBA};
    vc->pix_fmt = (enum AVPixelFormat)pick_fmt((const int *)codec->pix_fmts, vprefs, 4);
    if (vc->pix_fmt == AV_PIX_FMT_YUV420P || vc->pix_fmt == AV_PIX_FMT_YUVJ420P) {
      dw += dw % 2;
      dh += dh % 2;
    }
    double fps = first_fps;
    if (fps < 1 || fps > 120) fps = 25;
    int fi = (int)lround(fps);
    if (fi < 1) fi = 1;
    vc->width = dw;
    vc->height = dh;
    vc->time_base = (AVRational){1, fi};
    vc->framerate = (AVRational){fi, 1};
    if (o->crf > 0) {
      int q = o->crf;
      if (q < 2) q = 2;
      if (q > 31) q = 31;
      vc->flags |= AV_CODEC_FLAG_QSCALE;
      vc->global_quality = FF_QP2LAMBDA * q;
    } else {
      vc->bit_rate = 2000000;
    }
    FF(avcodec_open2(vc, codec, NULL), "Cannot open the video encoder");
    vout.stream = add_stream(oc, vc, "video", err);
    if (!vout.stream) goto done;
    vout.stream->avg_frame_rate = vout.stream->r_frame_rate = vc->framerate;
    vout.ctx = vc;
    if (used_video) *used_video = codec->name;
  }
  /* Audio encoder. */
  if (any_audio) {
    const char *name = pick_audio_codec(muxer, o->audio_codec);
    const AVCodec *codec = avcodec_find_encoder_by_name(name);
    if (!codec) FAILP("No audio encoder named '%s' in this FFmpeg build.", name);
    ac = avcodec_alloc_context3(codec);
    if (!ac) OOM();
    if (codec->capabilities & AV_CODEC_CAP_EXPERIMENTAL)
      ac->strict_std_compliance = FF_COMPLIANCE_EXPERIMENTAL;
    if (rate <= 0) rate = 48000;
    /* Opus takes 48 kHz only, AC-3 32 kHz and up: use the nearest the
     * encoder offers instead of failing to open it. */
    if (codec->supported_samplerates) {
      int best = codec->supported_samplerates[0];
      for (const int *r = codec->supported_samplerates; *r; r++)
        if (abs(*r - rate) < abs(best - rate)) best = *r;
      rate = best;
    }
    const int sprefs[] = {AV_SAMPLE_FMT_FLTP, AV_SAMPLE_FMT_S16,
                          AV_SAMPLE_FMT_S16P, AV_SAMPLE_FMT_FLT};
    ac->sample_rate = rate;
    ac->sample_fmt =
        (enum AVSampleFormat)pick_fmt((const int *)codec->sample_fmts, sprefs, 4);
    av_channel_layout_default(&ac->ch_layout, channels == 1 ? 1 : 2);
    ac->time_base = (AVRational){1, rate};
    ac->bit_rate = 128000;
    FF(avcodec_open2(ac, codec, NULL), "Cannot open the audio encoder");
    aout.stream = add_stream(oc, ac, "audio", err);
    if (!aout.stream) goto done;
    aout.ctx = ac;
    aout.frame_size = ac->frame_size > 0 ? ac->frame_size : 1024;
    aout.fifo = av_audio_fifo_alloc(ac->sample_fmt, ac->ch_layout.nb_channels,
                                    aout.frame_size);
    if (!aout.fifo) OOM();
    if (used_audio) *used_audio = codec->name;
  }
  if (!(oc->oformat->flags & AVFMT_NOFILE)) {
    if (em_ensure_parent(o->output, err) != 0) goto done;
    FF(avio_open(&oc->pb, o->output, AVIO_FLAG_WRITE), "Cannot write the output");
    out_open = 1;
  }
  FF(avformat_write_header(oc, NULL), "Cannot write the output header");
  header_written = 1;
  pkt = av_packet_alloc();
  frame = av_frame_alloc();
  if (!pkt || !frame) OOM();
  if (any_video && vstr) {
    vdec = open_decoder(vstr->codecpar, "video", err);
    if (!vdec) goto done;
  }
  if (any_audio && astr) {
    adec = open_decoder(astr->codecpar, "audio", err);
    if (!adec) goto done;
  }
  if (vdec && vout.ctx) {
    sws = sws_getContext(vdec->width, vdec->height, vdec->pix_fmt,
                         vout.ctx->width, vout.ctx->height, vout.ctx->pix_fmt,
                         SWS_BILINEAR, NULL, NULL, NULL);
    if (!sws) FAILP("Cannot scale the input video.");
    scaled = av_frame_alloc();
    if (!scaled) OOM();
    scaled->format = vout.ctx->pix_fmt;
    scaled->width = vout.ctx->width;
    scaled->height = vout.ctx->height;
    if (av_frame_get_buffer(scaled, 32) < 0) OOM();
  }
  if (adec && aout.ctx) {
    int r = swr_alloc_set_opts2(&swr, &aout.ctx->ch_layout, aout.ctx->sample_fmt,
                                aout.ctx->sample_rate, &adec->ch_layout,
                                adec->sample_fmt, adec->sample_rate, 0, NULL);
    if (r < 0 || swr_init(swr) < 0) FAILP("Cannot resample the input audio.");
  }
  /* Decode loop. */
  int trim = o->start > 0 || o->duration > 0, stop_early = 0, input_done = 0;
  while (!input_done && !failed && !cancelled && !stop_early) {
    int ret = av_read_frame(in, pkt);
    if (ret == AVERROR_EOF) {
      if (vdec) avcodec_send_packet(vdec, NULL);
      if (adec) avcodec_send_packet(adec, NULL);
      input_done = 1;
    } else if (ret < 0) {
      ff_set_err(err, ret, "Cannot read the input");
      failed = 1;
      break;
    }
    int is_video = ret >= 0 && vdec && pkt->stream_index == vidx;
    int is_audio = ret >= 0 && adec && pkt->stream_index == aidx;
    if (ret >= 0 && !is_video && !is_audio) { av_packet_unref(pkt); continue; }
    if (ret >= 0) {
      int r = avcodec_send_packet(is_video ? vdec : adec, pkt);
      av_packet_unref(pkt);
      if (r < 0 && r != AVERROR(EAGAIN)) {
        ff_set_err(err, r, "Cannot decode the input");
        failed = 1;
        break;
      }
    }
    for (int pass = 0; pass < 2 && !failed && !cancelled && !stop_early; pass++) {
      AVCodecContext *dc = pass == 0 ? vdec : adec;
      if (!dc) continue;
      for (;;) {
        if (em_cancelled()) { cancelled = 1; break; }
        int r = avcodec_receive_frame(dc, frame);
        if (r == AVERROR(EAGAIN) || r == AVERROR_EOF) break;
        if (r < 0) {
          ff_set_err(err, r, "Cannot decode a frame");
          failed = 1;
          break;
        }
        double t = frame->best_effort_timestamp == AV_NOPTS_VALUE
                       ? 0
                       : frame->best_effort_timestamp *
                             av_q2d(pass == 0 ? vstr->time_base : astr->time_base);
        if (trim) {
          if (o->start > 0 && t + 0.0005 < o->start) {
            av_frame_unref(frame);
            continue;
          }
          if (o->duration > 0 && t - o->start >= o->duration - 0.0005) {
            stop_early = 1;
            av_frame_unref(frame);
            break;
          }
        }
        if (pass == 0 && scaled) {
          if (av_frame_make_writable(scaled) < 0) {
            em_set_err(err, "Out of memory.");
            failed = 1;
            av_frame_unref(frame);
            break;
          }
          sws_scale(sws, (const uint8_t *const *)frame->data, frame->linesize, 0,
                    frame->height, scaled->data, scaled->linesize);
          scaled->pts = vout.next_pts++;
          if (send_frame(oc, &vout, scaled, err) != 0) failed = 1;
        } else if (pass == 1 && aout.ctx && swr) {
          int max_out = swr_get_out_samples(swr, frame->nb_samples);
          if (max_out > 0 &&
              resample_audio(oc, &aout, swr, frame, max_out, NULL, err) != 0)
            failed = 1;
        }
        av_frame_unref(frame);
        if (failed || stop_early) break;
      }
    }
  }
  /* Flush the audio resampler, the final audio frame and the encoders. */
  if (!failed && !cancelled && swr && aout.ctx) {
    for (int n, got; (n = swr_get_out_samples(swr, 0)) > 0;) {
      got = 0;
      if (resample_audio(oc, &aout, swr, NULL, n, &got, err) != 0) {
        failed = 1;
        break;
      }
      /* get_out_samples reports the delay bound, so a tail that yields
       * nothing must end the loop or it spins forever. */
      if (got == 0) break;
    }
  }
  if (!failed && !cancelled && aout.fifo && aout.ctx &&
      flush_audio(oc, &aout, err) != 0)
    failed = 1;
  if (!failed && !cancelled) {
    if (vout.ctx) {
      avcodec_send_frame(vout.ctx, NULL);
      if (drain_encoder(oc, &vout, err) != 0) failed = 1;
    }
    if (!failed && aout.ctx) {
      avcodec_send_frame(aout.ctx, NULL);
      if (drain_encoder(oc, &aout, err) != 0) failed = 1;
    }
  }
  if (header_written && !failed && !cancelled) {
    int r = av_write_trailer(oc);
    if (r < 0) {
      ff_set_err(err, r, "Cannot finish the output");
      failed = 1;
    }
  }
done:
  if (frame) av_frame_free(&frame);
  if (scaled) av_frame_free(&scaled);
  if (sws) sws_freeContext(sws);
  if (swr) swr_free(&swr);
  if (vdec) avcodec_free_context(&vdec);
  if (adec) avcodec_free_context(&adec);
  if (pkt) av_packet_free(&pkt);
  if (oc) {
    if (out_open) {
      int r = avio_closep(&oc->pb);
      if (r < 0 && !failed && !cancelled) {
        ff_set_err(err, r, "Cannot close the output");
        failed = 1;
      }
    }
    avformat_free_context(oc);
  }
  if (aout.fifo) av_audio_fifo_free(aout.fifo);
  if (vc) avcodec_free_context(&vc);
  if (ac) avcodec_free_context(&ac);
  if (in) avformat_close_input(&in);
  /* The early exits set the message and jump here, so the message decides
   * too: a refused output format or a missing encoder must not read as a
   * conversion that wrote nothing. */
  if (failed || (err && *err)) exit_code = -1;
  else if (cancelled) exit_code = 1;
  return exit_code;
}

/* ---- media ops ---- */

static int media_convert(const Json *j, Sb *out) {
  char *path = NULL, *output = NULL, *format = NULL, *vcodec = NULL,
       *acodec = NULL, *err = NULL;
  if (json_get_str(j->root, "path", &path) != 0 || !path ||
      json_get_str(j->root, "output", &output) != 0 || !output) {
    err = em_strdup("media.convert needs path and output.");
    goto done;
  }
  json_get_str(j->root, "format", &format);
  json_get_str(j->root, "video_codec", &vcodec);
  json_get_str(j->root, "audio_codec", &acodec);
  TranscodeOptions o;
  memset(&o, 0, sizeof(o));
  o.input = path;
  o.output = output;
  o.format = format && *format ? format : NULL;
  o.video_codec = vcodec && *vcodec ? vcodec : NULL;
  o.audio_codec = acodec && *acodec ? acodec : NULL;
  o.crf = json_int(json_member(j->root, "crf"), 0);
  o.max_width = json_int(json_member(j->root, "max_width"), 0);
  o.max_height = json_int(json_member(j->root, "max_height"), 0);
  o.start = json_double(json_member(j->root, "start"), 0);
  o.duration = json_double(json_member(j->root, "duration"), 0);
  o.no_audio = json_bool(json_member(j->root, "no_audio"), 0);
  o.no_video = json_bool(json_member(j->root, "no_video"), 0);
  const char *vname = NULL, *aname = NULL;
  int rc = transcode(&o, &vname, &aname, &err);
  if (rc == 1) {
    err = em_strdup("Stopped.");
  } else if (rc == 0) {
    Sb res;
    sb_init(&res);
    sb_puts(&res, "{\"output\":");
    sb_json_str(&res, output);
    sb_puts(&res, ",\"video_codec\":");
    if (vname) sb_json_str(&res, vname); else sb_puts(&res, "null");
    sb_puts(&res, ",\"audio_codec\":");
    if (aname) sb_json_str(&res, aname); else sb_puts(&res, "null");
    sb_putc(&res, '}');
    reply_result(out, &res);
  } else if (!err) {
    err = em_strdup("The conversion failed.");
  }
done:
  if (err) reply_fail_take(out, err);
  free(path);
  free(output);
  free(format);
  free(vcodec);
  free(acodec);
  return 0;
}

static int media_thumbnail(const Json *j, Sb *out) {
  char *path = NULL, *output = NULL, *format = NULL, *err = NULL;
  Decoder d;
  memset(&d, 0, sizeof(d));
  EmImage img;
  memset(&img, 0, sizeof(img));
  if (json_get_str(j->root, "path", &path) != 0 || !path ||
      json_get_str(j->root, "output", &output) != 0 || !output) {
    err = em_strdup("media.thumbnail needs path and output.");
    goto done;
  }
  json_get_str(j->root, "format", &format);
  double at = json_double(json_member(j->root, "time"), 1.0);
  if (at < 0) at = 0;
  int tw = json_int(json_member(j->root, "width"), 0);
  int th = json_int(json_member(j->root, "height"), 0);
  int vidx = -1;
  if (decoder_open(path, "video", &d, &vidx, &err) != 0) goto done;
  AVStream *st = d.fmt->streams[vidx];
  if (at > 0) {
    int64_t ts = (int64_t)(at / av_q2d(st->time_base));
    av_seek_frame(d.fmt, vidx, ts, AVSEEK_FLAG_BACKWARD);
    avcodec_flush_buffers(d.dec);
  }
  int got = 0, eof = 0;
  while (!got && !em_cancelled()) {
    int ret = av_read_frame(d.fmt, d.pkt);
    if (ret == AVERROR_EOF) {
      avcodec_send_packet(d.dec, NULL);
      eof = 1;
    } else if (ret < 0) {
      ff_set_err(&err, ret, "Cannot read the media");
      goto done;
    } else if (d.pkt->stream_index == vidx) {
      ret = avcodec_send_packet(d.dec, d.pkt);
      av_packet_unref(d.pkt);
      if (ret < 0 && ret != AVERROR(EAGAIN)) {
        ff_set_err(&err, ret, "Cannot decode the video");
        goto done;
      }
    } else {
      av_packet_unref(d.pkt);
      continue;
    }
    for (;;) {
      ret = avcodec_receive_frame(d.dec, d.frame);
      if (ret == AVERROR(EAGAIN)) break;
      if (ret == AVERROR_EOF) { eof = 1; break; }
      if (ret < 0) {
        ff_set_err(&err, ret, "Cannot decode the video");
        goto done;
      }
      double t = d.frame->best_effort_timestamp != AV_NOPTS_VALUE
                     ? d.frame->best_effort_timestamp * av_q2d(st->time_base)
                     : 0;
      if (t + 0.0005 >= at || at == 0) {
        got = 1;
        int dw = d.frame->width, dh = d.frame->height;
        if (tw > 0 || th > 0) {
          if (tw <= 0) tw = (int)((double)d.frame->width * th / d.frame->height);
          if (th <= 0) th = (int)((double)d.frame->height * tw / d.frame->width);
          em_fit(d.frame->width, d.frame->height, tw, th, 0, &dw, &dh);
        }
        img.width = dw;
        img.height = dh;
        if (frame_to_rgba(d.frame, dw, dh, &img.rgba, &err) != 0) {
          av_frame_unref(d.frame);
          goto done;
        }
        av_frame_unref(d.frame);
        break;
      }
      av_frame_unref(d.frame);
    }
    if (eof && !got) break;
  }
  if (em_cancelled()) { reply_fail(out, "Stopped."); goto done; }
  if (!got) FAIL("No frame at that time.");
  const char *f = format && *format ? format : em_extension(output);
  if (em_encode_image(output, f, 90, img.rgba, img.width, img.height, &err) != 0)
    goto done;
  if (em_cancelled()) FAIL("Stopped.");
  Sb res;
  sb_init(&res);
  sb_puts(&res, "{\"output\":");
  sb_json_str(&res, output);
  sb_printf(&res, ",\"width\":%d,\"height\":%d}", img.width, img.height);
  reply_result(out, &res);
done:
  decoder_free(&d);
  em_image_free(&img);
  free(path);
  free(output);
  free(format);
  if (err) reply_fail_take(out, err);
  return 0;
}

int op_media(const char *action, const Json *j, Sb *out) {
  media_init();
  if (!strcmp(action, "probe")) return media_probe(j, out);
  if (!strcmp(action, "convert")) return media_convert(j, out);
  if (!strcmp(action, "thumbnail")) return media_thumbnail(j, out);
  reply_fail(out, "Unknown media action: %s", action);
  return 0;
}
