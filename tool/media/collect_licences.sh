#!/usr/bin/env bash
# Collects the third-party licence texts from the media archives tool/media/build.sh
# fetches, into packages/entoli_media/assets/licenses/, from where
# tool/gen_licence.dart embeds them for the licence page.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root=$(cd "$here/../.." && pwd)
source "$here/versions.sh"

target=${1:-$(host_target)}
src=${SRC_DIR:-$here/build/src}
out=$root/packages/entoli_media/assets/licenses

pdfium=$src/pdfium-$target
ffmpeg=$src/ffmpeg-$target
magick=$src/imagemagick-$target
yyjson=$src/yyjson/yyjson-$YYJSON_VERSION

for d in "$pdfium" "$ffmpeg" "$magick" "$yyjson"; do
  [ -d "$d" ] || {
    echo "missing $d: run tool/media/build.sh $target first" >&2
    exit 1
  }
done

rm -rf "$out"
mkdir -p "$out/pdfium/third-party" "$out/ffmpeg" "$out/imagemagick" "$out/yyjson"

cp "$pdfium/LICENSE" "$out/pdfium/LICENSE.txt"
if [ -d "$pdfium/licenses" ]; then
  cp "$pdfium/licenses"/* "$out/pdfium/third-party/"
fi
# Only what the static library carries is shipped: rustc's 2.6 MB
# COPYRIGHT-library.html gets a pointer, libjpeg-turbo's .md.chromium already
# holds its full text, and the build tools and test fonts are dropped.
rm -f "$out/pdfium/third-party/rust-library.html" \
  "$out/pdfium/third-party"/depot_tools-* \
  "$out/pdfium/third-party/ninja-COPYING" \
  "$out/pdfium/third-party"/libc++*-LICENSE.TXT \
  "$out/pdfium/third-party/llvm-libc-LICENSE.TXT" \
  "$out/pdfium/third-party/libjpeg_turbo-LICENSE.md" \
  "$out/pdfium/third-party"/NotoSans*-LICENSE
cat > "$out/pdfium/third-party/rust-library-NOTICE.txt" <<EOF
PDFium is built with Rust support (enable_rust = true), which links the Rust
standard library. Its copyright notices are the rustc COPYRIGHT-library.html
shipped in the pinned release archive:
https://github.com/ByteRepair/pdfium/releases/tag/pdfium-$PDFIUM_REVISION
EOF
cp "$ffmpeg/LICENSE.md" "$out/ffmpeg/LICENSE.md"
cp "$ffmpeg/COPYING.LGPLv2.1" "$out/ffmpeg/COPYING.LGPLv2.1"
cp "$magick/LICENSE.md" "$out/imagemagick/LICENSE.md"
cp "$yyjson/LICENSE" "$out/yyjson/LICENSE.txt"

# The LGPL's written offer: the exact source this build was made from.
cat > "$out/ffmpeg/SOURCE.md" <<EOF
FFmpeg $FFMPEG_VERSION is shipped under the GNU Lesser General Public License, version
2.1 or later, built with --disable-gpl --disable-nonfree --disable-version3:
as separate shared libraries (EntoliMedia.framework on iOS links the static
archives, still a shared library the app embed and can replace).

Corresponding source for FFmpeg $FFMPEG_VERSION:
https://ffmpeg.org/releases/ffmpeg-$FFMPEG_VERSION.tar.xz
(upstream signature: $FFMPEG_SIG_URL)

The build configuration of each shipped binary is in the manifest.json beside
it in the ffmpeg-$target release archive:
https://github.com/ByteRepair/ffmpeg/releases/tag/ffmpeg-$FFMPEG_VERSION
EOF

echo "==> wrote $(find "$out" -type f | wc -l | tr -d ' ') licence files to $out"
