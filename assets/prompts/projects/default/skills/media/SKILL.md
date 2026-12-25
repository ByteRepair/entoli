---
name: media
description: Work with audio and video files in-process with nothing to install. Load it to inspect what a clip holds, convert between containers, codecs, sizes and qualities, trim, or take a thumbnail.
metadata:
  user-invocable: "false"
---

Loading this skill gives you the `media` tool. It runs in-process with nothing
to install; every path is relative to the workspace unless it is absolute, and a
path outside the workspaces is refused unless the user granted the folder.

Start with `probe` to see the container, duration, bit rate and each stream's
codec, dimensions, frame rate, sample rate and channel count, and to learn what
a conversion has to work with. A thumbnail is attached for you to read where
this model reads images.

The bundled FFmpeg has no GPL components: it decodes H.264, HEVC, VP8/VP9, MP3
and the rest, but encodes only the codecs it carries — MPEG-4, MPEG-2, GIF and
MJPEG video, AAC, Opus, FLAC, MP2, AC-3 and PCM audio, plus H.264 and HEVC
through VideoToolbox on Apple platforms. There is no x264 or x265 and no MP3
encoder: ask for a codec the build lacks and the error names what it has.

There is no `concat` action: joining files is not offered.
