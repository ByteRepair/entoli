---
name: media
description: Work with audio and video files in-process with nothing to install. Load it to inspect what a clip holds, convert between containers and codecs, trim, resize or change frame rate, extract the audio, take a thumbnail, or join files in order.
metadata:
  user-invocable: "false"
---

Loading this skill gives you the `media` tool. It runs in-process with nothing
to install; every path is relative to the workspace unless it is absolute.

Start with `probe` to see the container, duration, bit rate and each stream's
codec, dimensions, frame rate, sample rate and channel count. `convert` changes
the container, video or audio codec, quality (`crf` or a bitrate), dimensions,
frame rate and sample rate, and can trim with `start` and `duration`;
`extract_audio` writes the audio track alone; `thumbnail` renders one frame at
`time` to an image you can read; and `concat` joins files in the order given,
re-encoding them so mixed sizes and formats meet cleanly.

The bundled FFmpeg has no GPL components: it decodes H.264, HEVC, VP8/VP9, MP3
and the rest, but encodes only the codecs it carries — MPEG-4, MPEG-2, GIF and
MJPEG video, AAC, Opus, FLAC, MP2, AC-3 and PCM audio, plus H.264 and HEVC
through VideoToolbox on Apple platforms. There is no x264 or x265 and no MP3
encoder: ask for a codec the build lacks and the error names what it has.
