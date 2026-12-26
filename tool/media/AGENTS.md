# Bundled media libraries

PDFium, FFmpeg and ImageMagick ship with the app so the agent can read PDFs,
render pages, transcode audio and video and edit images with nothing
installed. One C shim in `tool/media/shim/` puts a fixed JSON ABI in front of
them; `packages/entoli_media` calls it over FFI on a worker isolate.

## Where the binaries come from

`versions.sh` pins one release tag and one archive SHA-256 per target and
library; three public ByteRepair repositories build and publish them.

- **ByteRepair/pdfium** — PDFium at the commit `REVISION` names, BSD-3-Clause
  with permissive dependencies; no MuPDF (AGPL) or Poppler (GPL).
- **ByteRepair/ffmpeg** — FFmpeg 8.1.4, shared (static archives on iOS, where
  a framework may not nest dylibs), no GPL, nonfree or version-3 code; its
  LGPL-2.1+ libraries and source offer ship beside the app.
- **ByteRepair/imagemagick** — ImageMagick 7.1.2-38, static, no modules or
  delegates; its licence is an Apache-2.0 derivative.
- **yyjson 0.13.0** — MIT, fetched at build time for the request parser.

## The shim

`tool/media/shim/entoli_media.h` is the whole ABI: fixed operations, not
arbitrary command lines:

- `entoli_media_call(call_id, op, request_json, &response_json)` returns one
  JSON response, `{"ok":true,"result":...}` or `{"ok":false,"error":"..."}`;
  `entoli_media_free` frees it.
- `entoli_media_cancel(call_id)` names the call the long loops check, so
  stopping a turn stops that transcode, render, extraction or merge and no
  other call's.
- `pdf.{info,extract_text,render,merge}` over PDFium. No encryption, signing
  or JavaScript.
- `media.{probe,convert,thumbnail}` over FFmpeg.
- `image.{identify,convert,resize,crop,rotate}` over ImageMagick, on RGBA
  pixels FFmpeg decodes and encodes.

The names live once in `packages/entoli_core/lib/model/media_tools.dart`
(`PdfOp`, `MediaOp`, `ImageOp`): the tools check what the model may send, the
shim what the libraries read. The shim writes the path its request names as
given; staging a write in `.entoli-tmp` and moving it into place only on
success belongs to `packages/entoli_media` (MIT, with the shim), so direct
callers of `NativeTools` get it and the core's tools stay thin.

## Building and testing

`tool/media/build.sh <target>...` fetches the pinned archives and yyjson,
checks every SHA-256, and stages each target in `build/media/<target>/`:
`libentoli_media.so` and FFmpeg's `lib*.so*` on Linux and Android,
`entoli_media.dll` and FFmpeg's `*.dll` on Windows, `EntoliMedia.framework` on
macOS and iOS. The Apple slices are assembled into
`tool/media/dist/EntoliMedia.xcframework` once, after all requested targets
are built. The macOS slice is a versioned framework bundle — binary and
`Info.plist` under `Versions/A`, the root names as symlinks, as macOS requires;
the iOS slices are shallow, as its frameworks are. The macOS framework carries
FFmpeg's dylibs in its `Frameworks/` directory; the iOS slices link FFmpeg's
static archives into the framework binary, since the App Store rejects a
framework with a nested `Frameworks` directory.

Windows is the one target that mixes C++ ABIs, and the only one whose pieces
are not all static archives. There is no GNU toolchain for Chromium, so the
PDFium archive is MSVC-ABI and ships as `pdfium.dll` with its import library,
and the shim — built with mingw, as ImageMagick and FFmpeg's Windows archives
are — meets it at the C API, as it meets FFmpeg's DLLs. ImageMagick's headers
mark its API `dllimport` on Windows unless `_LIB` is defined, which is why the
shim is compiled with it there.

`tool/media/test.sh [target]` builds the host target, links `test.c` against
it and runs every operation over inputs it writes itself; run it before
pushing a shim change (CI runs it in the `media` job on Linux and, for a pull
that touches `tool/media/`, in `media-windows`).

## Licences

`tool/media/shim`, `packages/entoli_media` and `tool/media/build.sh` are MIT
(`packages/entoli_media/LICENSE`); the thin `AgentTool` classes in
`entoli_core` stay AGPL-3.0. `collect_licences.sh` gathers the third-party
notices into `packages/entoli_media/assets/licenses/` for `gen_licence.dart`.
