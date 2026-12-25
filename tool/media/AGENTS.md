# Bundled media libraries

PDFium, FFmpeg and ImageMagick ship with the app so the agent can read PDFs,
render pages, transcode audio and video and edit images with nothing installed.
One C shim in `tool/media/shim/` puts a small fixed JSON ABI in front of all
three; the MIT Dart adapter `packages/entoli_media` calls it over FFI on a
worker isolate. See `packages/entoli_media/lib/AGENTS.md` for that half.

## Where the binaries come from

`versions.sh` pins one release tag and one archive SHA-256 per target and
library. The archives are built and published by three public repositories
under the ByteRepair org, never by Entoli:

- **ByteRepair/pdfium** — a mirror of `https://pdfium.googlesource.com/pdfium`
  at the commit `REVISION` names, plus `build.sh` and a build workflow. The
  release tag is `pdfium-<revision>`; each archive carries the static library,
  the public headers, `LICENSE`, the third-party licence texts and a manifest.
  BSD-3-Clause with permissive dependencies; no MuPDF (AGPL) or Poppler (GPL).
- **ByteRepair/ffmpeg** — a build repository for FFmpeg 8.1.4, not a mirror:
  `versions.sh` pins the upstream tarball, `build.sh` builds it shared with
  `--disable-gpl --disable-nonfree --disable-version3 --enable-zlib`. LGPL-2.1+
  is the one non-permissive component and ships as its own shared libraries,
  with notices and the source offer, beside the app. No x264/x265, no
  libfdk-aac, no MP3 encoder; VideoToolbox on Apple.
- **ByteRepair/imagemagick** — a build repository for ImageMagick 7.1.2-38,
  static with no modules and no delegates (so no Ghostscript or libheif). The
  ImageMagick License is an Apache-2.0 derivative.
- **jsmn v1.1.0** — MIT, fetched as GitHub's tag tarball and vendored into
  `tool/media/shim/jsmn.h` so the shim parses requests without a JSON library.

A bump is editing `versions.sh`; the CI caches are keyed on it.

## The shim

`tool/media/shim/entoli_media.h` is the whole ABI:

- `int entoli_media_call(op, request_json, &response_json)` returns one JSON
  response, `{"ok":true,"result":...}` or `{"ok":false,"error":"..."}` (or
  `"cancelled":true`), allocated by the library.
- `void entoli_media_free(char *)` frees it.
- `entoli_media_cancel` sets the atomic flag the long decode and page loops
  check, so stopping a turn stops a transcode or a long render. Each call
  starts with the flag cleared.

Operations are a fixed documented set, not arbitrary command lines:

- `pdf.{info,extract_text,render,merge,split,fill_form,create}` over PDFium.
  No encryption, signing or JavaScript.
- `media.{probe,convert,extract_audio,thumbnail,concat}` over FFmpeg.
- `image.{identify,convert,resize,crop,rotate,composite,montage,strip}` over
  ImageMagick, which works on RGBA pixels that FFmpeg decodes and encodes
  because the static ImageMagick has no codecs of its own.

The operation names are declared once in
`packages/entoli_core/lib/model/media_tools.dart` (`PdfOp`, `MediaOp`,
`ImageOp`), which the tools call, so the tool and this dispatcher cannot
drift. `args` is the shim's request object: the tools check what the model may
send, the shim validates what the libraries read.

Request parsing is `shim/jsmn_impl.c` + `shim.h`; errors are strings, nothing
crosses the boundary as an exception, and every allocation is freed.

## Building and testing

`tool/media/build.sh <target>` fetches the three pinned archives and jsmn,
checks every SHA-256, and stages:

- Linux: `build/media/linux-x64/libentoli_media.so` and FFmpeg's `lib*.so*`
  (`$ORIGIN` rpath); `linux/CMakeLists.txt` installs them into `lib/`.
- Android: `build/media/android-arm64/libentoli_media.so` and FFmpeg's
  `lib*.so`; `tool/android/stage.sh` packages them from `tool/android/dist`.
- Windows: `build/media/win-x64/entoli_media.dll` and FFmpeg's `*.dll` beside
  the exe.
- macOS and iOS: `build/media/<target>/EntoliMedia.framework` (the shim with
  PDFium and ImageMagick inside, FFmpeg's dylibs in `Frameworks/`), assembled
  into `tool/media/dist/EntoliMedia.xcframework` for the Runners to embed, the
  same way `tool/apple/mlx/build.sh` builds `EntoliMLX.xcframework`.

`tool/media/test.sh [target]` builds the host target, links `test.c` against
it and runs every operation over `fixtures/`, asserting the shapes the tools
rely on. Run it before pushing a shim change; CI runs it on Linux.

## Licences

`tool/media/shim`, `packages/entoli_media` and `tool/media/build.sh` are MIT
(`packages/entoli_media/LICENSE`). The thin `AgentTool` classes and ports that
must live in `entoli_core` stay under the repository's AGPL-3.0, as part of the
package the closed-source enterprise client already builds on; they are
first-party and can be excepted by the copyright holder if wanted.
`tool/media/collect_licences.sh` gathers the third-party notices into
`packages/entoli_media/assets/licenses/`, embedded by `tool/gen_licence.dart`
and shown on the licence page.
