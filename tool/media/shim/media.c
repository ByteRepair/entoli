/* FFmpeg operations: image decode/encode (shared with the PDF and image ops),
 * probe, convert, extract_audio, thumbnail and concat. */
#include "shim.h"

#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/avutil.h>
#include <libavutil/audio_fifo.h>
#include <libavutil/channel_layout.h>
#include <libavutil/error.h>
#include <libavutil/frame.h>
#include <libavutil/imgutils.h>
#include <libavutil/opt.h>
#include <libavutil/pixdesc.h>
#include <libswresample/swresample.h>
#include <libswscale/swscale.h>

static int g_media_ready = 0;

static void media_init(void) {
  if (g_media_ready) return;
  av_log_set_level(AV_LOG_ERROR);
  g_media_ready = 1;
}

static void ff_set_err(char **err, const char *what, int code) {
  if (!err || *err) return;
  char buf[128];
  buf[0] = '\0';
  if (code < 0) av_strerror(code, buf, sizeof(buf));
  if (buf[0]) {
    em_set_err(err, "%s: %s", what, buf);
  } else {
    em_set_err(err, "%s.", what);
  }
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

void em_image_encoder_names(Sb *sb) {
  media_init();
  static const char *names[] = {"png", "jpeg", "gif", "bmp", "tiff", "webp"};
  int first = 1;
  sb_putc(sb, '[');
  for (int i = 0; i < 6; i++) {
    const char *enc = image_encoder_for(names[i]);
    if (!has_encoder(enc)) continue;
    if (!first) sb_putc(sb, ',');
    first = 0;
    sb_json_str(sb, names[i]);
  }
  sb_putc(sb, ']');
}

void em_image_free(EmImage *img) {
  if (!img) return;
  free(img->rgba);
  img->rgba = NULL;
  img->width = 0;
  img->height = 0;
}

/* ---- image decode ---- */

typedef struct {
  AVFormatContext *fmt;
  AVCodecContext *dec;
  AVPacket *pkt;
  AVFrame *frame;
  SwsContext *sws;
} DecodeCtx;

static void decode_ctx_free(DecodeCtx *d) {
  if (d->sws) sws_freeContext(d->sws);
  if (d->frame) av_frame_free(&d->frame);
  if (d->pkt) av_packet_free(&d->pkt);
  if (d->dec) avcodec_free_context(&d->dec);
  if (d->fmt) avformat_close_input(&d->fmt);
  memset(d, 0, sizeof(*d));
}

static int frame_to_rgba(AVFrame *frame, int width, int height, uint8_t **out,
                         char **err) {
  SwsContext *sws = sws_getContext(frame->width, frame->height, frame->format,
                                   width, height, AV_PIX_FMT_RGBA,
                                   SWS_BILINEAR, NULL, NULL, NULL);
  if (!sws) {
    em_set_err(err, "Cannot convert the frame to RGBA.");
    return -1;
  }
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
  DecodeCtx d;
  memset(&d, 0, sizeof(d));
  int ret = avformat_open_input(&d.fmt, path, NULL, NULL);
  if (ret < 0) {
    ff_set_err(err, "Cannot open the image", ret);
    return -1;
  }
  ret = avformat_find_stream_info(d.fmt, NULL);
  if (ret < 0) {
    ff_set_err(err, "Cannot read the image", ret);
    decode_ctx_free(&d);
    return -1;
  }
  int vidx = av_find_best_stream(d.fmt, AVMEDIA_TYPE_VIDEO, -1, -1, NULL, 0);
  if (vidx < 0) {
    em_set_err(err, "%s holds no image.", path);
    decode_ctx_free(&d);
    return -1;
  }
  AVStream *st = d.fmt->streams[vidx];
  const AVCodec *dec = avcodec_find_decoder(st->codecpar->codec_id);
  if (!dec) {
    em_set_err(err, "No decoder for this image format.");
    decode_ctx_free(&d);
    return -1;
  }
  d.dec = avcodec_alloc_context3(dec);
  if (!d.dec) {
    em_set_err(err, "Out of memory.");
    decode_ctx_free(&d);
    return -1;
  }
  avcodec_parameters_to_context(d.dec, st->codecpar);
  d.dec->thread_count = 1;
  ret = avcodec_open2(d.dec, dec, NULL);
  if (ret < 0) {
    ff_set_err(err, "Cannot open the image decoder", ret);
    decode_ctx_free(&d);
    return -1;
  }
  d.pkt = av_packet_alloc();
  d.frame = av_frame_alloc();
  if (!d.pkt || !d.frame) {
    em_set_err(err, "Out of memory.");
    decode_ctx_free(&d);
    return -1;
  }

  int got = 0;
  while (!got) {
    ret = av_read_frame(d.fmt, d.pkt);
    if (ret == AVERROR_EOF) {
      avcodec_send_packet(d.dec, NULL);
    } else if (ret < 0) {
      ff_set_err(err, "Cannot read the image", ret);
      decode_ctx_free(&d);
      return -1;
    } else if (d.pkt->stream_index == vidx) {
      ret = avcodec_send_packet(d.dec, d.pkt);
      av_packet_unref(d.pkt);
      if (ret < 0 && ret != AVERROR(EAGAIN)) {
        ff_set_err(err, "Cannot decode the image", ret);
        decode_ctx_free(&d);
        return -1;
      }
    } else {
      av_packet_unref(d.pkt);
      continue;
    }
    for (;;) {
      ret = avcodec_receive_frame(d.dec, d.frame);
      if (ret == AVERROR(EAGAIN)) break;
      if (ret == AVERROR_EOF) {
        if (!got) {
          em_set_err(err, "The image has no decodable frame.");
          decode_ctx_free(&d);
          return -1;
        }
        break;
      }
      if (ret < 0) {
        ff_set_err(err, "Cannot decode the image", ret);
        decode_ctx_free(&d);
        return -1;
      }
      got = 1;
      out->width = d.frame->width;
      out->height = d.frame->height;
      if (frame_to_rgba(d.frame, out->width, out->height, &out->rgba, err) !=
          0) {
        decode_ctx_free(&d);
        em_image_free(out);
        return -1;
      }
      av_frame_unref(d.frame);
      break;
    }
    if (ret == AVERROR_EOF && got) break;
  }
  decode_ctx_free(&d);
  return 0;
}

/* ---- image encode ---- */

static enum AVPixelFormat pick_pix_fmt(const AVCodec *codec,
                                       const enum AVPixelFormat *prefs,
                                       int nprefs) {
  if (!codec->pix_fmts) return prefs[0];
  for (int i = 0; i < nprefs; i++) {
    for (const enum AVPixelFormat *p = codec->pix_fmts; *p != AV_PIX_FMT_NONE;
         p++) {
      if (*p == prefs[i]) return prefs[i];
    }
  }
  return codec->pix_fmts[0];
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
  const AVCodec *codec =
      enc_name ? avcodec_find_encoder_by_name(enc_name) : NULL;
  if (!codec) {
    Sb avail;
    sb_init(&avail);
    em_image_encoder_names(&avail);
    em_set_err(err, "No encoder for %s in this FFmpeg build; it has: %s.",
               fmt && *fmt ? fmt : "that format", avail.p ? avail.p : "none");
    sb_free(&avail);
    return -1;
  }
  int ret;
  AVCodecContext *ctx = avcodec_alloc_context3(codec);
  AVFormatContext *oc = NULL;
  AVFrame *frame = NULL;
  AVPacket *pkt = NULL;
  SwsContext *sws = NULL;
  int out_open = 0;
  if (!ctx) {
    em_set_err(err, "Out of memory.");
    return -1;
  }
  ctx->width = width;
  ctx->height = height;
  ctx->time_base = (AVRational){1, 25};
  ctx->framerate = (AVRational){25, 1};
  const enum AVPixelFormat prefs[] = {AV_PIX_FMT_RGBA, AV_PIX_FMT_YUVJ420P,
                                      AV_PIX_FMT_YUV420P, AV_PIX_FMT_RGB24};
  ctx->pix_fmt = pick_pix_fmt(codec, prefs, 4);
  if (quality < 1) quality = 90;
  if (quality > 100) quality = 100;
  int qscale = 31 - (quality * 29 / 100);
  if (qscale < 2) qscale = 2;
  if (qscale > 31) qscale = 31;
  ctx->flags |= AV_CODEC_FLAG_QSCALE;
  ctx->global_quality = FF_QP2LAMBDA * qscale;
  ret = avcodec_open2(ctx, codec, NULL);
  if (ret < 0) {
    ff_set_err(err, "Cannot open the image encoder", ret);
    goto fail;
  }
  ret = avformat_alloc_output_context2(&oc, NULL, "image2", path);
  if (ret < 0 || !oc) {
    ff_set_err(err, "Cannot create the output image", ret);
    goto fail;
  }
  AVStream *st = avformat_new_stream(oc, NULL);
  if (!st) {
    em_set_err(err, "Out of memory.");
    goto fail;
  }
  ret = avcodec_parameters_from_context(st->codecpar, ctx);
  if (ret < 0) {
    ff_set_err(err, "Cannot describe the image stream", ret);
    goto fail;
  }
  st->time_base = ctx->time_base;
  ret = avio_open(&oc->pb, path, AVIO_FLAG_WRITE);
  if (ret < 0) {
    ff_set_err(err, "Cannot write the image", ret);
    goto fail;
  }
  out_open = 1;
  ret = avformat_write_header(oc, NULL);
  if (ret < 0) {
    ff_set_err(err, "Cannot write the image header", ret);
    goto fail;
  }
  frame = av_frame_alloc();
  pkt = av_packet_alloc();
  if (!frame || !pkt) {
    em_set_err(err, "Out of memory.");
    goto fail;
  }
  frame->format = ctx->pix_fmt;
  frame->width = width;
  frame->height = height;
  ret = av_frame_get_buffer(frame, 32);
  if (ret < 0) {
    ff_set_err(err, "Cannot allocate a frame", ret);
    goto fail;
  }
  sws = sws_getContext(width, height, AV_PIX_FMT_RGBA, width, height,
                       ctx->pix_fmt, SWS_BILINEAR, NULL, NULL, NULL);
  if (!sws) {
    em_set_err(err, "Cannot convert the image to the encoder's format.");
    goto fail;
  }
  const uint8_t *src[4] = {rgba, NULL, NULL, NULL};
  int src_stride[4] = {width * 4, 0, 0, 0};
  sws_scale(sws, src, src_stride, 0, height, frame->data, frame->linesize);
  frame->pts = 0;
  frame->quality = ctx->global_quality;
  ret = avcodec_send_frame(ctx, frame);
  if (ret < 0) {
    ff_set_err(err, "Cannot encode the image", ret);
    goto fail;
  }
  ret = avcodec_send_frame(ctx, NULL);
  if (ret < 0 && ret != AVERROR_EOF) {
    ff_set_err(err, "Cannot encode the image", ret);
    goto fail;
  }
  for (;;) {
    ret = avcodec_receive_packet(ctx, pkt);
    if (ret == AVERROR(EAGAIN) || ret == AVERROR_EOF) break;
    if (ret < 0) {
      ff_set_err(err, "Cannot encode the image", ret);
      goto fail;
    }
    pkt->stream_index = st->index;
    pkt->pts = pkt->dts = 0;
    pkt->duration = 1;
    ret = av_interleaved_write_frame(oc, pkt);
    av_packet_unref(pkt);
    if (ret < 0) {
      ff_set_err(err, "Cannot write the image", ret);
      goto fail;
    }
  }
  av_write_trailer(oc);
  av_packet_free(&pkt);
  av_frame_free(&frame);
  sws_freeContext(sws);
  avio_closep(&oc->pb);
  avformat_free_context(oc);
  avcodec_free_context(&ctx);
  return 0;

fail:
  if (pkt) av_packet_free(&pkt);
  if (frame) av_frame_free(&frame);
  if (sws) sws_freeContext(sws);
  if (oc) {
    if (out_open) avio_closep(&oc->pb);
    avformat_free_context(oc);
  }
  avcodec_free_context(&ctx);
  return -1;
}

/* ---- probe ---- */

static int media_probe(const Json *j, Sb *out) {
  char *path = NULL;
  if (json_get_str(j, j->root, "path", &path) != 0 || !path) {
    reply_fail(out, "media.probe needs a path.");
    return 0;
  }
  AVFormatContext *fmt = NULL;
  int ret = avformat_open_input(&fmt, path, NULL, NULL);
  if (ret < 0) {
    char *err = NULL;
    ff_set_err(&err, "Cannot open the media", ret);
    free(path);
    reply_fail_take(out, err);
    return 0;
  }
  ret = avformat_find_stream_info(fmt, NULL);
  if (ret < 0) {
    char *err = NULL;
    ff_set_err(&err, "Cannot read the media", ret);
    avformat_close_input(&fmt);
    free(path);
    reply_fail_take(out, err);
    return 0;
  }
  Sb res;
  sb_init(&res);
  sb_puts(&res, "{\"format\":");
  sb_json_str(&res, fmt->iformat && fmt->iformat->name
                        ? fmt->iformat->name
                        : "");
  double duration = fmt->duration != AV_NOPTS_VALUE
                        ? (double)fmt->duration / AV_TIME_BASE
                        : 0.0;
  sb_printf(&res, ",\"duration\":%.3f,\"bit_rate\":%lld,\"streams\":[",
            duration, (long long)fmt->bit_rate);
  int first = 1;
  for (unsigned i = 0; i < fmt->nb_streams; i++) {
    AVStream *st = fmt->streams[i];
    AVCodecParameters *par = st->codecpar;
    if (par->codec_type != AVMEDIA_TYPE_VIDEO &&
        par->codec_type != AVMEDIA_TYPE_AUDIO &&
        par->codec_type != AVMEDIA_TYPE_SUBTITLE) {
      continue;
    }
    const char *type = par->codec_type == AVMEDIA_TYPE_VIDEO   ? "video"
                       : par->codec_type == AVMEDIA_TYPE_AUDIO ? "audio"
                                                               : "subtitle";
    if (!first) sb_putc(&res, ',');
    first = 0;
    sb_printf(&res, "{\"index\":%u,\"type\":\"%s\",\"codec\":", i, type);
    sb_json_str(&res, avcodec_get_name(par->codec_id));
    if (par->codec_type == AVMEDIA_TYPE_VIDEO) {
      double fps = 0;
      if (st->avg_frame_rate.num > 0 && st->avg_frame_rate.den > 0) {
        fps = av_q2d(st->avg_frame_rate);
      }
      sb_printf(&res, ",\"width\":%d,\"height\":%d,\"fps\":%.3f",
                par->width, par->height, fps);
    }
    if (par->codec_type == AVMEDIA_TYPE_AUDIO) {
      sb_printf(&res, ",\"sample_rate\":%d,\"channels\":%d",
                par->sample_rate, par->ch_layout.nb_channels);
    }
    double sdur = 0;
    if (st->duration != AV_NOPTS_VALUE && st->time_base.den) {
      sdur = (double)st->duration * av_q2d(st->time_base);
    }
    sb_printf(&res, ",\"bit_rate\":%lld,\"duration\":%.3f}",
              (long long)par->bit_rate, sdur);
  }
  sb_puts(&res, "]}");
  avformat_close_input(&fmt);
  free(path);
  Sb wrapped;
  sb_init(&wrapped);
  sb_puts(&wrapped, "{\"ok\":true,\"result\":");
  if (res.p) sb_putn(&wrapped, res.p, res.len);
  sb_putc(&wrapped, '}');
  if (wrapped.fail) {
    reply_fail(out, "Out of memory.");
  } else {
    out->len = 0;
    out->fail = 0;
    sb_putn(out, wrapped.p, wrapped.len);
  }
  sb_free(&res);
  sb_free(&wrapped);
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
  const char *output;
  const char *format;
  const char *video_codec;
  const char *audio_codec;
  int crf;
  int64_t video_bitrate;
  int64_t audio_bitrate;
  int max_width;
  int max_height;
  double fps;
  int sample_rate;
  double start;
  double duration;
  int no_audio;
  int no_video;
  int allow_trim;
} TranscodeOptions;

static const char *pick_video_codec(const char *muxer, const char *requested) {
  if (requested && *requested) return requested;
  if (!muxer) return "mpeg4";
  if (em_ci_eq(muxer, "gif")) return "gif";
  if (em_ci_eq(muxer, "webm")) {
    if (has_encoder("libvpx-vp9")) return "libvpx-vp9";
    if (has_encoder("libvpx")) return "libvpx";
    return "libvpx";
  }
  if (has_encoder("h264_videotoolbox") &&
      (em_ci_eq(muxer, "mp4") || em_ci_eq(muxer, "mov") ||
       em_ci_eq(muxer, "matroska"))) {
    return "h264_videotoolbox";
  }
  return "mpeg4";
}

static const char *pick_audio_codec(const char *muxer, const char *requested) {
  if (requested && *requested) return requested;
  if (!muxer) return "aac";
  if (em_ci_eq(muxer, "ogg") || em_ci_eq(muxer, "webm") ||
      em_ci_eq(muxer, "opus")) {
    return "opus";
  }
  if (em_ci_eq(muxer, "flac")) return "flac";
  if (em_ci_eq(muxer, "wav") || em_ci_eq(muxer, "w64") ||
      em_ci_eq(muxer, "aiff")) {
    return "pcm_s16le";
  }
  if (em_ci_eq(muxer, "avi")) return "mp2";
  if (em_ci_eq(muxer, "mp3")) return "libmp3lame";
  return "aac";
}

static enum AVSampleFormat pick_sample_fmt(const AVCodec *codec) {
  if (!codec->sample_fmts) return AV_SAMPLE_FMT_FLTP;
  const enum AVSampleFormat prefs[] = {AV_SAMPLE_FMT_FLTP, AV_SAMPLE_FMT_S16,
                                       AV_SAMPLE_FMT_S16P, AV_SAMPLE_FMT_FLT};
  for (int i = 0; i < 4; i++) {
    for (const enum AVSampleFormat *p = codec->sample_fmts;
         *p != AV_SAMPLE_FMT_NONE; p++) {
      if (*p == prefs[i]) return prefs[i];
    }
  }
  return codec->sample_fmts[0];
}

static int write_encoded_packet(AVFormatContext *oc, AVCodecContext *enc,
                                AVStream *st, AVPacket *pkt, char **err) {
  pkt->stream_index = st->index;
  av_packet_rescale_ts(pkt, enc->time_base, st->time_base);
  int ret = av_interleaved_write_frame(oc, pkt);
  if (ret < 0) {
    ff_set_err(err, "Cannot write an output packet", ret);
    return -1;
  }
  return 0;
}

static int drain_encoder(AVFormatContext *oc, OutStream *os, char **err) {
  AVPacket *pkt = av_packet_alloc();
  if (!pkt) {
    em_set_err(err, "Out of memory.");
    return -1;
  }
  int failed = 0;
  for (;;) {
    int ret = avcodec_receive_packet(os->ctx, pkt);
    if (ret == AVERROR(EAGAIN) || ret == AVERROR_EOF) break;
    if (ret < 0) {
      ff_set_err(err, "Cannot encode", ret);
      failed = 1;
      break;
    }
    if (pkt->duration == 0) pkt->duration = 1;
    if (write_encoded_packet(oc, os->ctx, os->stream, pkt, err) != 0) {
      failed = 1;
      av_packet_unref(pkt);
      break;
    }
    av_packet_unref(pkt);
  }
  av_packet_free(&pkt);
  return failed ? -1 : 0;
}

static int send_video_frame(AVFormatContext *oc, OutStream *os,
                            AVFrame *frame, char **err) {
  frame->pts = os->next_pts++;
  if (os->ctx->flags & AV_CODEC_FLAG_QSCALE) {
    frame->quality = os->ctx->global_quality;
  }
  int ret = avcodec_send_frame(os->ctx, frame);
  if (ret < 0) {
    ff_set_err(err, "Cannot encode a video frame", ret);
    return -1;
  }
  return drain_encoder(oc, os, err);
}

static int send_audio_frame(AVFormatContext *oc, OutStream *os,
                            AVFrame *frame, char **err) {
  frame->pts = os->next_pts;
  os->next_pts += frame->nb_samples;
  if (os->ctx->flags & AV_CODEC_FLAG_QSCALE) {
    frame->quality = os->ctx->global_quality;
  }
  int ret = avcodec_send_frame(os->ctx, frame);
  if (ret < 0) {
    ff_set_err(err, "Cannot encode an audio frame", ret);
    return -1;
  }
  return drain_encoder(oc, os, err);
}

/* Audio encoders with a fixed frame size (AAC's 1024 samples) refuse any
 * other size, so resampled audio goes through a FIFO and leaves in whole
 * frames. The final partial frame is padded with silence. */
static int pump_audio(AVFormatContext *oc, OutStream *os, char **err) {
  while (av_audio_fifo_size(os->fifo) >= os->frame_size) {
    AVFrame *f = av_frame_alloc();
    if (!f) {
      em_set_err(err, "Out of memory.");
      return -1;
    }
    f->format = os->ctx->sample_fmt;
    f->sample_rate = os->ctx->sample_rate;
    av_channel_layout_copy(&f->ch_layout, &os->ctx->ch_layout);
    f->nb_samples = os->frame_size;
    if (av_frame_get_buffer(f, 0) < 0) {
      av_frame_free(&f);
      em_set_err(err, "Out of memory.");
      return -1;
    }
    av_audio_fifo_read(os->fifo, (void **)f->extended_data, os->frame_size);
    int r = send_audio_frame(oc, os, f, err);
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
  AVFrame *f = av_frame_alloc();
  if (!f) {
    em_set_err(err, "Out of memory.");
    return -1;
  }
  f->format = os->ctx->sample_fmt;
  f->sample_rate = os->ctx->sample_rate;
  av_channel_layout_copy(&f->ch_layout, &os->ctx->ch_layout);
  f->nb_samples = os->frame_size;
  if (av_frame_get_buffer(f, 0) < 0) {
    av_frame_free(&f);
    em_set_err(err, "Out of memory.");
    return -1;
  }
  av_audio_fifo_read(os->fifo, (void **)f->extended_data, remain);
  av_samples_set_silence(f->extended_data, remain, os->frame_size - remain,
                         os->ctx->ch_layout.nb_channels, os->ctx->sample_fmt);
  int r = send_audio_frame(oc, os, f, err);
  av_frame_free(&f);
  return r;
}

static void fit_within(int sw, int sh, int max_w, int max_h, int *dw, int *dh) {
  double w = sw, h = sh;
  if (max_w > 0 && w > max_w) {
    double s = (double)max_w / w;
    w = max_w;
    h = h * s;
  }
  if (max_h > 0 && h > max_h) {
    double s = (double)max_h / h;
    h = max_h;
    w = w * s;
  }
  *dw = (int)lround(w);
  *dh = (int)lround(h);
  if (*dw < 1) *dw = 1;
  if (*dh < 1) *dh = 1;
}

static int transcode(char **inputs, int ninputs, const TranscodeOptions *o,
                     const char **used_video, const char **used_audio,
                     char **err) {
  media_init();
  AVFormatContext **in = NULL;
  int *vidx = NULL, *aidx = NULL;
  AVFormatContext *oc = NULL;
  AVCodecContext *vc = NULL, *ac = NULL;
  OutStream vout, aout;
  memset(&vout, 0, sizeof(vout));
  memset(&aout, 0, sizeof(aout));
  AVPacket *pkt = NULL;
  int out_open = 0;
  int header_written = 0;
  int failed = 0;
  int cancelled = 0;
  int exit_code = 0;
  if (used_video) *used_video = NULL;
  if (used_audio) *used_audio = NULL;

  in = (AVFormatContext **)calloc((size_t)ninputs, sizeof(*in));
  vidx = (int *)calloc((size_t)ninputs, sizeof(int));
  aidx = (int *)calloc((size_t)ninputs, sizeof(int));
  if (!in || !vidx || !aidx) {
    em_set_err(err, "Out of memory.");
    goto done;
  }
  for (int i = 0; i < ninputs; i++) vidx[i] = aidx[i] = -1;

  int any_video = 0, any_audio = 0;
  int first_vw = 0, first_vh = 0;
  double first_fps = 0;
  int first_rate = 0, first_channels = 0;
  for (int i = 0; i < ninputs; i++) {
    int ret = avformat_open_input(&in[i], inputs[i], NULL, NULL);
    if (ret < 0) {
      ff_set_err(err, "Cannot open an input", ret);
      goto done;
    }
    ret = avformat_find_stream_info(in[i], NULL);
    if (ret < 0) {
      ff_set_err(err, "Cannot read an input", ret);
      goto done;
    }
    vidx[i] = av_find_best_stream(in[i], AVMEDIA_TYPE_VIDEO, -1, -1, NULL, 0);
    aidx[i] = av_find_best_stream(in[i], AVMEDIA_TYPE_AUDIO, -1, -1, NULL, 0);
    if (vidx[i] >= 0) {
      any_video = 1;
      if (!first_vw) {
        AVStream *st = in[i]->streams[vidx[i]];
        first_vw = st->codecpar->width;
        first_vh = st->codecpar->height;
        if (st->avg_frame_rate.num > 0 && st->avg_frame_rate.den > 0) {
          first_fps = av_q2d(st->avg_frame_rate);
        }
      }
    }
    if (aidx[i] >= 0) {
      any_audio = 1;
      if (!first_rate) {
        AVStream *st = in[i]->streams[aidx[i]];
        first_rate = st->codecpar->sample_rate;
        first_channels = st->codecpar->ch_layout.nb_channels;
      }
    }
  }
  if (o->no_video) any_video = 0;
  if (o->no_audio) any_audio = 0;
  if (ninputs == 0 || (!any_video && !any_audio)) {
    em_set_err(err, "There is no audio or video stream to convert.");
    goto done;
  }

  int ret = avformat_alloc_output_context2(&oc, NULL, o->format, o->output);
  if (ret < 0 || !oc) {
    ff_set_err(err, "Unknown output format", ret);
    goto done;
  }
  const char *muxer = oc->oformat->name;

  /* Video encoder. */
  if (any_video) {
    const char *name = pick_video_codec(muxer, o->video_codec);
    const AVCodec *codec = avcodec_find_encoder_by_name(name);
    if (!codec) {
      em_set_err(err,
                 "No video encoder named '%s' in this FFmpeg build. It has "
                 "mpeg4, mpeg2video, mpeg1video, gif, mjpeg%s.",
                 name,
                 has_encoder("h264_videotoolbox")
                     ? ", h264_videotoolbox and hevc_videotoolbox"
                     : "");
      goto done;
    }
    vc = avcodec_alloc_context3(codec);
    if (!vc) {
      em_set_err(err, "Out of memory.");
      goto done;
    }
    int dw = first_vw > 0 ? first_vw : 640;
    int dh = first_vh > 0 ? first_vh : 360;
    if (o->max_width > 0 || o->max_height > 0) {
      fit_within(first_vw > 0 ? first_vw : dw, first_vh > 0 ? first_vh : dh,
                 o->max_width, o->max_height, &dw, &dh);
    }
    const enum AVPixelFormat vprefs[] = {AV_PIX_FMT_YUV420P,
                                         AV_PIX_FMT_YUVJ420P, AV_PIX_FMT_RGB8,
                                         AV_PIX_FMT_RGBA};
    vc->pix_fmt = pick_pix_fmt(codec, vprefs, 4);
    if (vc->pix_fmt == AV_PIX_FMT_YUV420P || vc->pix_fmt == AV_PIX_FMT_YUVJ420P) {
      if (dw % 2) dw++;
      if (dh % 2) dh++;
    }
    double fps = o->fps > 0 ? o->fps : first_fps;
    if (fps < 1 || fps > 120) fps = 25;
    int fi = (int)lround(fps);
    if (fi < 1) fi = 1;
    vc->width = dw;
    vc->height = dh;
    vc->time_base = (AVRational){1, fi};
    vc->framerate = (AVRational){fi, 1};
    if (o->video_bitrate > 0) {
      vc->bit_rate = o->video_bitrate;
    } else if (o->crf > 0) {
      int q = o->crf;
      if (q < 2) q = 2;
      if (q > 31) q = 31;
      vc->flags |= AV_CODEC_FLAG_QSCALE;
      vc->global_quality = FF_QP2LAMBDA * q;
    } else {
      vc->bit_rate = 2000000;
    }
    ret = avcodec_open2(vc, codec, NULL);
    if (ret < 0) {
      ff_set_err(err, "Cannot open the video encoder", ret);
      goto done;
    }
    AVStream *st = avformat_new_stream(oc, NULL);
    if (!st) {
      em_set_err(err, "Out of memory.");
      goto done;
    }
    ret = avcodec_parameters_from_context(st->codecpar, vc);
    if (ret < 0) {
      ff_set_err(err, "Cannot describe the video stream", ret);
      goto done;
    }
    st->time_base = vc->time_base;
    st->avg_frame_rate = vc->framerate;
    st->r_frame_rate = vc->framerate;
    vout.ctx = vc;
    vout.stream = st;
    vout.next_pts = 0;
    if (used_video) *used_video = codec->name;
  }

  /* Audio encoder. */
  if (any_audio) {
    const char *name = pick_audio_codec(muxer, o->audio_codec);
    const AVCodec *codec = avcodec_find_encoder_by_name(name);
    if (!codec) {
      em_set_err(err,
                 "No audio encoder named '%s' in this FFmpeg build. It has "
                 "aac, opus, flac, mp2, ac3 and pcm_s16le; mp3 encoding is "
                 "not included.",
                 name);
      goto done;
    }
    ac = avcodec_alloc_context3(codec);
    if (!ac) {
      em_set_err(err, "Out of memory.");
      goto done;
    }
    int rate = o->sample_rate > 0 ? o->sample_rate
                                  : (first_rate > 0 ? first_rate : 48000);
    if (codec->supported_samplerates) {
      int best = 0;
      for (const int *p = codec->supported_samplerates; *p; p++) {
        if (*p == rate) {
          best = rate;
          break;
        }
        if (!best || abs(*p - rate) < abs(best - rate)) best = *p;
      }
      if (best) rate = best;
    }
    int channels = first_channels >= 2 ? 2 : (first_channels == 1 ? 1 : 2);
    if (codec->ch_layouts) {
      int ok = 0;
      for (const AVChannelLayout *l = codec->ch_layouts; l->nb_channels; l++) {
        if (l->nb_channels == channels) {
          ok = 1;
          break;
        }
      }
      if (!ok) channels = codec->ch_layouts[0].nb_channels;
    }
    ac->sample_rate = rate;
    ac->sample_fmt = pick_sample_fmt(codec);
    av_channel_layout_default(&ac->ch_layout, channels);
    ac->time_base = (AVRational){1, rate};
    ac->bit_rate = o->audio_bitrate > 0 ? o->audio_bitrate : 128000;
    ret = avcodec_open2(ac, codec, NULL);
    if (ret < 0) {
      ff_set_err(err, "Cannot open the audio encoder", ret);
      goto done;
    }
    AVStream *st = avformat_new_stream(oc, NULL);
    if (!st) {
      em_set_err(err, "Out of memory.");
      goto done;
    }
    ret = avcodec_parameters_from_context(st->codecpar, ac);
    if (ret < 0) {
      ff_set_err(err, "Cannot describe the audio stream", ret);
      goto done;
    }
    st->time_base = ac->time_base;
    aout.ctx = ac;
    aout.stream = st;
    aout.next_pts = 0;
    aout.frame_size = ac->frame_size > 0 ? ac->frame_size : 1024;
    aout.fifo = av_audio_fifo_alloc(ac->sample_fmt, ac->ch_layout.nb_channels,
                                    aout.frame_size);
    if (!aout.fifo) {
      em_set_err(err, "Out of memory.");
      goto done;
    }
    if (used_audio) *used_audio = codec->name;
  }

  if (!(oc->oformat->flags & AVFMT_NOFILE)) {
    ret = avio_open(&oc->pb, o->output, AVIO_FLAG_WRITE);
    if (ret < 0) {
      ff_set_err(err, "Cannot write the output", ret);
      goto done;
    }
    out_open = 1;
  }
  ret = avformat_write_header(oc, NULL);
  if (ret < 0) {
    ff_set_err(err, "Cannot write the output header", ret);
    goto done;
  }
  header_written = 1;

  pkt = av_packet_alloc();
  if (!pkt) {
    em_set_err(err, "Out of memory.");
    goto done;
  }

  int trim = o->allow_trim && ninputs == 1 &&
             (o->start > 0 || o->duration > 0);
  int stop_early = 0;

  for (int i = 0; i < ninputs && !failed && !cancelled && !stop_early; i++) {
    AVCodecContext *vdec = NULL, *adec = NULL;
    SwsContext *sws = NULL;
    SwrContext *swr = NULL;
    AVFrame *frame = av_frame_alloc();
    AVStream *vstr = vidx[i] >= 0 ? in[i]->streams[vidx[i]] : NULL;
    AVStream *astr = aidx[i] >= 0 ? in[i]->streams[aidx[i]] : NULL;
    if (!frame) {
      em_set_err(err, "Out of memory.");
      failed = 1;
      break;
    }
    if (any_video && vstr) {
      const AVCodec *dec = avcodec_find_decoder(vstr->codecpar->codec_id);
      if (!dec) {
        em_set_err(err, "No decoder for the input video (%s).",
                   avcodec_get_name(vstr->codecpar->codec_id));
        failed = 1;
      } else {
        vdec = avcodec_alloc_context3(dec);
        if (vdec) {
          avcodec_parameters_to_context(vdec, vstr->codecpar);
          if (avcodec_open2(vdec, dec, NULL) < 0) {
            em_set_err(err, "Cannot open the video decoder.");
            failed = 1;
          }
        }
      }
    }
    if (any_audio && astr && !failed) {
      const AVCodec *dec = avcodec_find_decoder(astr->codecpar->codec_id);
      if (!dec) {
        em_set_err(err, "No decoder for the input audio (%s).",
                   avcodec_get_name(astr->codecpar->codec_id));
        failed = 1;
      } else {
        adec = avcodec_alloc_context3(dec);
        if (adec) {
          avcodec_parameters_to_context(adec, astr->codecpar);
          if (avcodec_open2(adec, dec, NULL) < 0) {
            em_set_err(err, "Cannot open the audio decoder.");
            failed = 1;
          }
        }
      }
    }
    if (!failed && vdec && vout.ctx) {
      sws = sws_getContext(vdec->width, vdec->height, vdec->pix_fmt,
                           vout.ctx->width, vout.ctx->height,
                           vout.ctx->pix_fmt, SWS_BILINEAR, NULL, NULL, NULL);
      if (!sws) {
        em_set_err(err, "Cannot scale the input video.");
        failed = 1;
      }
    }
    if (!failed && adec && aout.ctx) {
      int r = swr_alloc_set_opts2(&swr, &aout.ctx->ch_layout,
                                  aout.ctx->sample_fmt, aout.ctx->sample_rate,
                                  &adec->ch_layout, adec->sample_fmt,
                                  adec->sample_rate, 0, NULL);
      if (r < 0 || swr_init(swr) < 0) {
        em_set_err(err, "Cannot resample the input audio.");
        failed = 1;
      }
    }
    if (failed) {
      av_frame_free(&frame);
      if (sws) sws_freeContext(sws);
      if (swr) swr_free(&swr);
      if (vdec) avcodec_free_context(&vdec);
      if (adec) avcodec_free_context(&adec);
      break;
    }

    AVFrame *scaled = NULL;
    /* Decode loop. */
    int input_done = 0;
    while (!input_done && !failed && !cancelled && !stop_early) {
      ret = av_read_frame(in[i], pkt);
      if (ret == AVERROR_EOF) {
        if (vdec) avcodec_send_packet(vdec, NULL);
        if (adec) avcodec_send_packet(adec, NULL);
        input_done = 1;
      } else if (ret < 0) {
        ff_set_err(err, "Cannot read the input", ret);
        failed = 1;
        break;
      }
      int is_video = ret >= 0 && vdec && pkt->stream_index == vidx[i];
      int is_audio = ret >= 0 && adec && pkt->stream_index == aidx[i];
      if (ret >= 0 && !is_video && !is_audio) {
        av_packet_unref(pkt);
        continue;
      }
      if (ret >= 0) {
        int r = avcodec_send_packet(is_video ? vdec : adec, pkt);
        av_packet_unref(pkt);
        if (r < 0 && r != AVERROR(EAGAIN)) {
          ff_set_err(err, "Cannot decode the input", r);
          failed = 1;
          break;
        }
      }
      for (int pass = 0; pass < 2 && !failed && !cancelled && !stop_early;
           pass++) {
        AVCodecContext *dc = pass == 0 ? vdec : adec;
        if (!dc) continue;
        for (;;) {
          if (em_cancelled()) {
            cancelled = 1;
            break;
          }
          int r = avcodec_receive_frame(dc, frame);
          if (r == AVERROR(EAGAIN) || r == AVERROR_EOF) break;
          if (r < 0) {
            ff_set_err(err, "Cannot decode a frame", r);
            failed = 1;
            break;
          }
          double t = 0;
          if (frame->best_effort_timestamp != AV_NOPTS_VALUE) {
            t = frame->best_effort_timestamp *
                av_q2d(pass == 0 ? vstr->time_base : astr->time_base);
          }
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
          if (pass == 0 && vout.ctx && sws) {
            if (!scaled) {
              scaled = av_frame_alloc();
              if (scaled) {
                scaled->format = vout.ctx->pix_fmt;
                scaled->width = vout.ctx->width;
                scaled->height = vout.ctx->height;
                if (av_frame_get_buffer(scaled, 32) < 0) {
                  av_frame_free(&scaled);
                }
              }
            }
            if (!scaled) {
              em_set_err(err, "Out of memory.");
              failed = 1;
              av_frame_unref(frame);
              break;
            }
            if (av_frame_make_writable(scaled) < 0) {
              em_set_err(err, "Out of memory.");
              failed = 1;
              av_frame_unref(frame);
              break;
            }
            sws_scale(sws, (const uint8_t *const *)frame->data,
                      frame->linesize, 0, frame->height, scaled->data,
                      scaled->linesize);
            if (send_video_frame(oc, &vout, scaled, err) != 0) failed = 1;
          } else if (pass == 1 && aout.ctx && swr) {
            int max_out = swr_get_out_samples(swr, frame->nb_samples);
            if (max_out > 0) {
              AVFrame *af = av_frame_alloc();
              if (!af) {
                em_set_err(err, "Out of memory.");
                failed = 1;
              } else {
                af->format = aout.ctx->sample_fmt;
                af->sample_rate = aout.ctx->sample_rate;
                av_channel_layout_copy(&af->ch_layout, &aout.ctx->ch_layout);
                af->nb_samples = max_out;
                if (av_frame_get_buffer(af, 0) < 0) {
                  em_set_err(err, "Out of memory.");
                  failed = 1;
                } else {
                  int conv = swr_convert(
                      swr, af->extended_data, max_out,
                      (const uint8_t **)frame->extended_data,
                      frame->nb_samples);
                  if (conv < 0) {
                    ff_set_err(err, "Cannot resample the audio", conv);
                    failed = 1;
                  } else if (conv > 0) {
                    af->nb_samples = conv;
                    if (push_audio(oc, &aout, af->extended_data, conv, err) != 0)
                      failed = 1;
                  }
                }
                av_frame_free(&af);
              }
            }
          }
          av_frame_unref(frame);
          if (failed || stop_early) break;
        }
      }
    }

    /* Flush audio resampler. */
    if (!failed && !cancelled && swr && aout.ctx) {
      for (;;) {
        int n = swr_get_out_samples(swr, 0);
        if (n <= 0) break;
        AVFrame *af = av_frame_alloc();
        if (!af) {
          em_set_err(err, "Out of memory.");
          failed = 1;
          break;
        }
        af->format = aout.ctx->sample_fmt;
        af->sample_rate = aout.ctx->sample_rate;
        av_channel_layout_copy(&af->ch_layout, &aout.ctx->ch_layout);
        af->nb_samples = n;
        if (av_frame_get_buffer(af, 0) < 0) {
          av_frame_free(&af);
          em_set_err(err, "Out of memory.");
          failed = 1;
          break;
        }
        int conv = swr_convert(swr, af->extended_data, n, NULL, 0);
        if (conv <= 0) {
          av_frame_free(&af);
          break;
        }
        af->nb_samples = conv;
        if (push_audio(oc, &aout, af->extended_data, conv, err) != 0) failed = 1;
        av_frame_free(&af);
        if (failed) break;
      }
    }
    if (scaled) av_frame_free(&scaled);
    av_frame_free(&frame);
    if (sws) sws_freeContext(sws);
    if (swr) swr_free(&swr);
    if (vdec) avcodec_free_context(&vdec);
    if (adec) avcodec_free_context(&adec);
  }

  /* Pad and send the final partial audio frame, then flush the encoders. */
  if (!failed && !cancelled && aout.fifo && aout.ctx) {
    if (flush_audio(oc, &aout, err) != 0) failed = 1;
  }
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
    ret = av_write_trailer(oc);
    if (ret < 0) {
      ff_set_err(err, "Cannot finish the output", ret);
      failed = 1;
    }
  }

done:
  if (pkt) av_packet_free(&pkt);
  if (oc) {
    if (out_open) avio_closep(&oc->pb);
    avformat_free_context(oc);
  }
  if (vout.fifo) av_audio_fifo_free(vout.fifo);
  if (aout.fifo) av_audio_fifo_free(aout.fifo);
  if (vc) avcodec_free_context(&vc);
  if (ac) avcodec_free_context(&ac);
  for (int i = 0; i < ninputs; i++) {
    if (in && in[i]) avformat_close_input(&in[i]);
  }
  free(in);
  free(vidx);
  free(aidx);
  /* The early exits set the message and jump here, so the message decides
   * too: a refused output format or a missing encoder must not read as a
   * conversion that wrote nothing. */
  if (failed || (err && *err)) {
    exit_code = -1;
  } else if (cancelled) {
    exit_code = 1;
  }
  return exit_code;
}

/* ---- media ops ---- */

static int parse_string_array(const Json *j, const char *key, char ***out,
                              int *count, char **err) {
  *out = NULL;
  *count = 0;
  int arr = json_get(j, j->root, key);
  int n = json_array_len(j, arr);
  if (n <= 0) return 0;
  char **list = (char **)calloc((size_t)n, sizeof(char *));
  if (!list) {
    em_set_err(err, "Out of memory.");
    return -1;
  }
  int got = 0;
  for (int i = 0; i < n; i++) {
    int tok = json_array_at(j, arr, i);
    char *s = NULL;
    if (json_string_dup(j, tok, &s) == 0 && s) list[got++] = s;
  }
  *out = list;
  *count = got;
  return 0;
}

static void free_strings(char **list, int count) {
  if (!list) return;
  for (int i = 0; i < count; i++) free(list[i]);
  free(list);
}

static void result_output(Sb *out, const char *output, int has_video,
                          const char *vname, int has_audio,
                          const char *aname) {
  Sb res;
  sb_init(&res);
  sb_puts(&res, "{\"output\":");
  sb_json_str(&res, output);
  sb_puts(&res, ",\"video_codec\":");
  if (has_video) sb_json_str(&res, vname); else sb_puts(&res, "null");
  sb_puts(&res, ",\"audio_codec\":");
  if (has_audio) sb_json_str(&res, aname); else sb_puts(&res, "null");
  sb_putc(&res, '}');
  if (res.fail) {
    reply_fail(out, "Out of memory.");
  } else {
    reply_ok_begin(out);
    sb_putn(out, res.p, res.len);
    reply_ok_end(out);
  }
  sb_free(&res);
}

static int media_convert_like(const Json *j, Sb *out, int audio_only) {
  char *path = NULL, *output = NULL, *format = NULL, *vcodec = NULL,
       *acodec = NULL;
  if (json_get_str(j, j->root, "path", &path) != 0 || !path ||
      json_get_str(j, j->root, "output", &output) != 0 || !output) {
    reply_fail(out, "%s needs path and output.",
               audio_only ? "media.extract_audio" : "media.convert");
    free(path);
    free(output);
    return 0;
  }
  json_get_str(j, j->root, "format", &format);
  json_get_str(j, j->root, "video_codec", &vcodec);
  json_get_str(j, j->root, "audio_codec", &acodec);
  char *vbitrate = NULL, *abitrate = NULL;
  json_get_str(j, j->root, "video_bitrate", &vbitrate);
  json_get_str(j, j->root, "audio_bitrate", &abitrate);
  TranscodeOptions o;
  memset(&o, 0, sizeof(o));
  o.output = output;
  o.format = format && *format ? format : NULL;
  o.video_codec = vcodec && *vcodec ? vcodec : NULL;
  o.audio_codec = acodec && *acodec ? acodec : NULL;
  o.crf = json_int(j, json_get(j, j->root, "crf"), 0);
  o.video_bitrate = vbitrate ? (int64_t)(atof(vbitrate) * (strchr(vbitrate, 'k') || strchr(vbitrate, 'K') ? 1000.0 : strchr(vbitrate, 'm') || strchr(vbitrate, 'M') ? 1000000.0 : 1.0)) : json_int64(j, json_get(j, j->root, "video_bitrate"), 0);
  o.audio_bitrate = abitrate ? (int64_t)(atof(abitrate) * (strchr(abitrate, 'k') || strchr(abitrate, 'K') ? 1000.0 : strchr(abitrate, 'm') || strchr(abitrate, 'M') ? 1000000.0 : 1.0)) : json_int64(j, json_get(j, j->root, "audio_bitrate"), 0);
  o.max_width = json_int(j, json_get(j, j->root, "max_width"), 0);
  o.max_height = json_int(j, json_get(j, j->root, "max_height"), 0);
  o.fps = json_double(j, json_get(j, j->root, "fps"), 0);
  o.sample_rate = json_int(j, json_get(j, j->root, "sample_rate"), 0);
  o.start = json_double(j, json_get(j, j->root, "start"), 0);
  o.duration = json_double(j, json_get(j, j->root, "duration"), 0);
  o.no_audio = json_bool(j, json_get(j, j->root, "no_audio"), 0);
  o.no_video = audio_only || json_bool(j, json_get(j, j->root, "no_video"), 0);
  o.allow_trim = 1;
  if (audio_only) o.video_codec = NULL;

  char *inputs[1] = {path};
  char *err = NULL;
  const char *vname = NULL, *aname = NULL;
  int rc = transcode(inputs, 1, &o, &vname, &aname, &err);
  free(path);
  free(format);
  free(vcodec);
  free(acodec);
  free(vbitrate);
  free(abitrate);
  if (rc == 1) {
    reply_cancel(out);
  } else if (rc < 0) {
    free(output);
    reply_fail_take(out, err ? err : em_strdup("The conversion failed."));
    return 0;
  } else {
    result_output(out, output, vname != NULL, vname ? vname : "",
                  aname != NULL, aname ? aname : "");
  }
  free(output);
  return 0;
}

static int media_concat(const Json *j, Sb *out) {
  char **inputs = NULL;
  int ninputs = 0;
  char *output = NULL, *format = NULL, *vcodec = NULL, *acodec = NULL;
  char *err = NULL;
  if (parse_string_array(j, "inputs", &inputs, &ninputs, &err) != 0) {
    reply_fail_take(out, err);
    return 0;
  }
  if (ninputs < 2 || json_get_str(j, j->root, "output", &output) != 0 ||
      !output) {
    free_strings(inputs, ninputs);
    free(output);
    reply_fail(out, "media.concat needs inputs (two or more files) and output.");
    return 0;
  }
  json_get_str(j, j->root, "format", &format);
  json_get_str(j, j->root, "video_codec", &vcodec);
  json_get_str(j, j->root, "audio_codec", &acodec);
  TranscodeOptions o;
  memset(&o, 0, sizeof(o));
  o.output = output;
  o.format = format && *format ? format : NULL;
  o.video_codec = vcodec && *vcodec ? vcodec : NULL;
  o.audio_codec = acodec && *acodec ? acodec : NULL;
  o.no_audio = json_bool(j, json_get(j, j->root, "no_audio"), 0);
  o.no_video = json_bool(j, json_get(j, j->root, "no_video"), 0);
  o.allow_trim = 0;
  const char *vname = NULL, *aname = NULL;
  int rc = transcode(inputs, ninputs, &o, &vname, &aname, &err);
  free_strings(inputs, ninputs);
  free(format);
  free(vcodec);
  free(acodec);
  if (rc == 1) {
    reply_cancel(out);
  } else if (rc < 0) {
    free(output);
    reply_fail_take(out, err ? err : em_strdup("The concatenation failed."));
    return 0;
  } else {
    result_output(out, output, vname != NULL, vname ? vname : "",
                  aname != NULL, aname ? aname : "");
  }
  free(output);
  return 0;
}

static int media_thumbnail(const Json *j, Sb *out) {
  char *path = NULL, *output = NULL, *format = NULL;
  if (json_get_str(j, j->root, "path", &path) != 0 || !path ||
      json_get_str(j, j->root, "output", &output) != 0 || !output) {
    reply_fail(out, "media.thumbnail needs path and output.");
    free(path);
    free(output);
    return 0;
  }
  json_get_str(j, j->root, "format", &format);
  double at = json_double(j, json_get(j, j->root, "time"), 1.0);
  if (at < 0) at = 0;
  int tw = json_int(j, json_get(j, j->root, "width"), 0);
  int th = json_int(j, json_get(j, j->root, "height"), 0);
  media_init();
  char *err = NULL;
  AVFormatContext *fmt = NULL;
  AVCodecContext *dec = NULL;
  AVFrame *frame = NULL;
  AVPacket *pkt = NULL;
  EmImage img;
  memset(&img, 0, sizeof(img));
  int ret = avformat_open_input(&fmt, path, NULL, NULL);
  if (ret < 0) {
    ff_set_err(&err, "Cannot open the media", ret);
    goto fail;
  }
  ret = avformat_find_stream_info(fmt, NULL);
  if (ret < 0) {
    ff_set_err(&err, "Cannot read the media", ret);
    goto fail;
  }
  int vidx = av_find_best_stream(fmt, AVMEDIA_TYPE_VIDEO, -1, -1, NULL, 0);
  if (vidx < 0) {
    em_set_err(&err, "%s holds no video stream.", path);
    goto fail;
  }
  AVStream *st = fmt->streams[vidx];
  const AVCodec *codec = avcodec_find_decoder(st->codecpar->codec_id);
  if (!codec) {
    em_set_err(&err, "No decoder for the video.");
    goto fail;
  }
  dec = avcodec_alloc_context3(codec);
  if (!dec) {
    em_set_err(&err, "Out of memory.");
    goto fail;
  }
  avcodec_parameters_to_context(dec, st->codecpar);
  dec->thread_count = 1;
  if (avcodec_open2(dec, codec, NULL) < 0) {
    em_set_err(&err, "Cannot open the video decoder.");
    goto fail;
  }
  if (at > 0) {
    int64_t ts = (int64_t)(at / av_q2d(st->time_base));
    av_seek_frame(fmt, vidx, ts, AVSEEK_FLAG_BACKWARD);
    avcodec_flush_buffers(dec);
  }
  pkt = av_packet_alloc();
  frame = av_frame_alloc();
  if (!pkt || !frame) {
    em_set_err(&err, "Out of memory.");
    goto fail;
  }
  int got = 0;
  int eof = 0;
  while (!got) {
    if (em_cancelled()) {
      av_packet_free(&pkt);
      av_frame_free(&frame);
      if (dec) avcodec_free_context(&dec);
      if (fmt) avformat_close_input(&fmt);
      free(path);
      free(output);
      free(format);
      reply_cancel(out);
      return 0;
    }
    ret = av_read_frame(fmt, pkt);
    if (ret == AVERROR_EOF) {
      avcodec_send_packet(dec, NULL);
      eof = 1;
    } else if (ret < 0) {
      ff_set_err(&err, "Cannot read the media", ret);
      goto fail;
    } else if (pkt->stream_index == vidx) {
      ret = avcodec_send_packet(dec, pkt);
      av_packet_unref(pkt);
      if (ret < 0 && ret != AVERROR(EAGAIN)) {
        ff_set_err(&err, "Cannot decode the video", ret);
        goto fail;
      }
    } else {
      av_packet_unref(pkt);
      continue;
    }
    for (;;) {
      ret = avcodec_receive_frame(dec, frame);
      if (ret == AVERROR(EAGAIN)) break;
      if (ret == AVERROR_EOF) {
        eof = 1;
        break;
      }
      if (ret < 0) {
        ff_set_err(&err, "Cannot decode the video", ret);
        goto fail;
      }
      double t = frame->best_effort_timestamp != AV_NOPTS_VALUE
                     ? frame->best_effort_timestamp * av_q2d(st->time_base)
                     : 0;
      if (t + 0.0005 >= at || eof || at == 0) {
        got = 1;
        int dw = frame->width, dh = frame->height;
        if (tw > 0 || th > 0) {
          if (tw <= 0) tw = (int)((double)frame->width * th / frame->height);
          if (th <= 0) th = (int)((double)frame->height * tw / frame->width);
          fit_within(frame->width, frame->height, tw, th, &dw, &dh);
        }
        img.width = dw;
        img.height = dh;
        if (frame_to_rgba(frame, dw, dh, &img.rgba, &err) != 0) {
          av_frame_unref(frame);
          goto fail;
        }
        av_frame_unref(frame);
        break;
      }
      av_frame_unref(frame);
    }
    if (eof && !got) break;
  }
  av_packet_free(&pkt);
  av_frame_free(&frame);
  avcodec_free_context(&dec);
  avformat_close_input(&fmt);
  if (!got) {
    em_set_err(&err, "No frame at that time.");
    goto fail;
  }
  {
    const char *f = format && *format ? format : em_extension(output);
    if (em_encode_image(output, f, 90, img.rgba, img.width, img.height, &err) !=
        0) {
      em_image_free(&img);
      goto fail;
    }
  }
  em_image_free(&img);
  {
    Sb res;
    sb_init(&res);
    sb_puts(&res, "{\"files\":[");
    sb_json_str(&res, output);
    sb_puts(&res, "],\"output\":");
    sb_json_str(&res, output);
    sb_putc(&res, '}');
    if (res.fail) {
      reply_fail(out, "Out of memory.");
    } else {
      reply_ok_begin(out);
      sb_putn(out, res.p, res.len);
      reply_ok_end(out);
    }
    sb_free(&res);
  }
  free(path);
  free(output);
  free(format);
  return 0;

fail:
  if (pkt) av_packet_free(&pkt);
  if (frame) av_frame_free(&frame);
  if (dec) avcodec_free_context(&dec);
  if (fmt) avformat_close_input(&fmt);
  em_image_free(&img);
  free(path);
  free(output);
  free(format);
  reply_fail_take(out, err ? err : em_strdup("The thumbnail failed."));
  return 0;
}

int op_media(const char *action, const Json *j, Sb *out) {
  media_init();
  if (!strcmp(action, "probe")) return media_probe(j, out);
  if (!strcmp(action, "convert")) return media_convert_like(j, out, 0);
  if (!strcmp(action, "extract_audio")) return media_convert_like(j, out, 1);
  if (!strcmp(action, "thumbnail")) return media_thumbnail(j, out);
  if (!strcmp(action, "concat")) return media_concat(j, out);
  reply_fail(out, "Unknown media action: %s", action);
  return 0;
}
