#!/usr/bin/env bash
# Builds the media shim for one target, against the pinned PDFium, FFmpeg and
# ImageMagick release archives, and stages it where the app bundles it from.
#
#   tool/media/build.sh linux-x64
#
# The host must match the target: Linux for android/linux, macOS for ios/macos,
# Windows (Git Bash) for win. Targets: android-arm64, ios-device-arm64,
# ios-simulator-arm64, macos-arm64, linux-x64, win-x64.
#
# Output:
#   build/media/<target>/libentoli_media.{so,dylib}, entoli_media.dll
#   build/media/<target>/*.so, *.dll (FFmpeg's shared libraries, beside it)
#   macOS/iOS: build/media/<target>/EntoliMedia.framework, and
#              tool/media/dist/EntoliMedia.xcframework from the slices present.
set -euo pipefail

target=${1:?usage: build.sh <target>}
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root=$(cd "$here/../.." && pwd)
source "$here/versions.sh"
source "$root/tool/fetch.sh"

work=${WORK_DIR:-$here/build}
stage=${MEDIA_STAGE_DIR:-$root/build/media}/$target
jobs=${JOBS:-$(nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 4)}

case $target in
  android-arm64)       os=android cpu=arm64 host=linux ;;
  ios-device-arm64)    os=ios     cpu=arm64 host=mac ;;
  ios-simulator-arm64) os=ios     cpu=arm64 host=mac ;;
  macos-arm64)         os=mac     cpu=arm64 host=mac ;;
  linux-x64)           os=linux   cpu=x64   host=linux ;;
  win-x64)             os=win     cpu=x64   host=win ;;
  *) echo "unknown target: $target" >&2; exit 2 ;;
esac

case $(uname -s) in
  Linux)        here_host=linux ;;
  Darwin)       here_host=mac ;;
  MINGW*|MSYS*) here_host=win ;;
  *)            here_host=$(uname -s) ;;
esac
if [ "$here_host" != "$host" ]; then
  echo "$target builds on $host, not $here_host" >&2
  exit 2
fi

sha_for() {
  local prefix=$1 name
  name=$(printf '%s' "$target" | tr 'a-z-' 'A-Z_')
  eval "printf '%s' \"\${${prefix}_SHA256_${name}}\""
}

mkdir -p "$work/src" "$work/jsmn" "$stage"
cd "$work"

echo "==> fetching $target's libraries"
fetch "$PDFIUM_URL/pdfium-$target.tar.gz" "pdfium-$target.tar.gz" \
  "$(sha_for PDFIUM)"
fetch "$FFMPEG_URL/ffmpeg-$target.tar.gz" "ffmpeg-$target.tar.gz" \
  "$(sha_for FFMPEG)"
fetch "$IMAGEMAGICK_URL/imagemagick-$target.tar.gz" \
  "imagemagick-$target.tar.gz" "$(sha_for IMAGEMAGICK)"
fetch "$JSMN_URL" "jsmn-$JSMN_VERSION.tar.gz" "$JSMN_SHA256"

unpack() {
  local file=$1 dest=$2 marker=$3
  [ -e "$dest/$marker" ] && return
  rm -rf "$dest"
  mkdir -p "$dest"
  tar -C "$dest" -xf "$file"
}
unpack "pdfium-$target.tar.gz" "src/pdfium-$target" "manifest.json"
unpack "ffmpeg-$target.tar.gz" "src/ffmpeg-$target" "manifest.json"
unpack "imagemagick-$target.tar.gz" "src/imagemagick-$target" "manifest.json"
unpack "jsmn-$JSMN_VERSION.tar.gz" "src/jsmn" "jsmn-$JSMN_VERSION/jsmn.h"
cp "src/jsmn/jsmn-$JSMN_VERSION/jsmn.h" "jsmn/jsmn.h"

pdfium=$work/src/pdfium-$target
ffmpeg=$work/src/ffmpeg-$target
magick=$work/src/imagemagick-$target

inc=(
  -I "$here/shim"
  -I "$work/jsmn"
  -I "$pdfium/include"
  -I "$ffmpeg/include"
  -I "$magick/include/ImageMagick-7"
)
# ImageMagick was built with quantum depth 16 and no HDRI (repos/imagemagick);
# its headers refuse to compile without the matching defines.
defs=(-DMAGICKCORE_QUANTUM_DEPTH=16 -DMAGICKCORE_HDRI_ENABLE=0)
sources=(
  "$here/shim/entoli_media.c"
  "$here/shim/jsmn_impl.c"
  "$here/shim/pdf.c"
  "$here/shim/media.c"
  "$here/shim/image.c"
)

shopt -s nullglob
magick_libs=("$magick"/lib/libMagickWand-*.a "$magick"/lib/libMagickCore-*.a)
shopt -u nullglob
if [ ${#magick_libs[@]} -ne 2 ]; then
  echo "expected MagickWand and MagickCore archives in $magick/lib" >&2
  exit 1
fi

rm -rf "$stage"
mkdir -p "$stage"

# Compiles the shim's C sources with [cc] and links with [cxx]: PDFium and
# ImageMagick are C++, and a C driver links no C++ runtime.
build_shared_unix() {
  local cc=$1 cxx=$2 out=$3 libs=("${@:4}")
  local objects=() src obj
  mkdir -p "$work/objects"
  for src in "${sources[@]}"; do
    obj="$work/objects/$(basename "${src%.c}").o"
    $cc -O2 -fPIC -fvisibility=hidden -std=c11 -w "${defs[@]}" "${inc[@]}" \
      -c "$src" -o "$obj"
    objects+=("$obj")
  done
  $cxx -O2 -shared "${objects[@]}" \
    -Wl,--version-script,"$here/shim/exports.map" -o "$out" "${libs[@]}"
}

# Assembles the XCFramework from whichever Apple slices have been built.
xcframework() {
  local dist=${XCFRAMEWORK_DIR:-$here/dist}
  local args=()
  for t in ios-device-arm64 ios-simulator-arm64 macos-arm64; do
    local fw
    fw=${MEDIA_STAGE_DIR:-$root/build/media}/$t/EntoliMedia.framework
    if [ -d "$fw" ]; then args+=(-framework "$fw"); fi
  done
  [ ${#args[@]} -gt 0 ] || return 0
  mkdir -p "$dist"
  rm -rf "$dist/EntoliMedia.xcframework"
  xcodebuild -create-xcframework "${args[@]}" \
    -output "$dist/EntoliMedia.xcframework" >/dev/null
  echo "==> wrote $dist/EntoliMedia.xcframework"
}

case $target in
  linux-x64)
    echo "==> linking libentoli_media.so (linux-x64)"
    build_shared_unix cc c++ "$stage/libentoli_media.so" \
      -Wl,-soname,libentoli_media.so -Wl,-rpath,'$ORIGIN' \
      -Wl,--no-undefined -static-libstdc++ -static-libgcc \
      "$pdfium/lib/libpdfium.a" "${magick_libs[@]}" \
      -L"$ffmpeg/lib" -lavcodec -lavformat -lavutil -lswscale -lswresample \
      -lm -lpthread -ldl
    strip --strip-unneeded "$stage/libentoli_media.so"
    cp -a "$ffmpeg/lib"/lib*.so* "$stage/"
    ;;

  android-arm64)
    ndk=${ANDROID_NDK_ROOT:-${ANDROID_NDK_LATEST_HOME:?ANDROID_NDK_ROOT must point at an NDK}}
    tc=$ndk/toolchains/llvm/prebuilt/linux-x86_64
    cc=$tc/bin/aarch64-linux-android26-clang
    cxx=$tc/bin/aarch64-linux-android26-clang++
    echo "==> linking libentoli_media.so (android-arm64)"
    build_shared_unix "$cc" "$cxx" "$stage/libentoli_media.so" \
      -Wl,-soname,libentoli_media.so \
      -Wl,--no-undefined -Wl,-z,max-page-size=16384 -static-libstdc++ \
      "$pdfium/lib/libpdfium.a" "${magick_libs[@]}" \
      -L"$ffmpeg/lib" -lavcodec -lavformat -lavutil -lswscale -lswresample \
      -lm -llog
    "$tc/bin/llvm-strip" --strip-unneeded "$stage/libentoli_media.so"
    cp -a "$ffmpeg/lib"/lib*.so* "$stage/"
    ;;

  win-x64)
    echo "==> linking entoli_media.dll (win-x64)"
    mkdir -p "$work/objects"
    win_objects=()
    for src in "${sources[@]}"; do
      obj="$work/objects/$(basename "${src%.c}").o"
      gcc -O2 -std=c11 -w "${defs[@]}" "${inc[@]}" -c "$src" -o "$obj"
      win_objects+=("$obj")
    done
    g++ -O2 "${win_objects[@]}" \
      -shared -Wl,--exclude-all-symbols -Wl,--out-implib,"$work/entoli_media.dll.a" \
      -static-libstdc++ -static-libgcc \
      "$pdfium/lib/pdfium.lib" "${magick_libs[@]}" \
      -L"$ffmpeg/lib" -lavcodec -lavformat -lavutil -lswscale -lswresample \
      -lm -lpthread \
      -o "$stage/entoli_media.dll"
    strip --strip-unneeded "$stage/entoli_media.dll"
    cp -a "$ffmpeg/bin"/*.dll "$stage/"
    ;;

  macos-arm64|ios-device-arm64|ios-simulator-arm64)
    if [ "$target" = macos-arm64 ]; then
      cc=clang
      arch=(-arch arm64 -mmacosx-version-min=15.0)
      sysroot=()
      frameworks=(-framework Foundation -framework CoreFoundation
        -framework CoreGraphics -framework CoreText -framework ImageIO
        -framework AppKit -framework CoreServices -framework Security)
      plist_min='<key>LSMinimumSystemVersion</key><string>15.0</string>'
    else
      sdk=iphoneos
      min=-miphoneos-version-min=26.0
      sim=""
      if [ "$target" = ios-simulator-arm64 ]; then
        sdk=iphonesimulator
        min=-mios-simulator-version-min=26.0
        sim="-simulator"
      fi
      cc=$(xcrun --sdk "$sdk" -f clang)
      sysroot=(-isysroot "$(xcrun --sdk "$sdk" --show-sdk-path)")
      arch=(-arch arm64 -target "arm64-apple-ios26.0$sim")
      frameworks=(-framework Foundation -framework CoreFoundation
        -framework CoreGraphics -framework CoreText -framework ImageIO
        -framework UIKit -framework MobileCoreServices -framework Security)
      plist_min='<key>MinimumOSVersion</key><string>26.0</string>'
    fi
    echo "==> building EntoliMedia.framework ($target)"
    fw=$stage/EntoliMedia.framework
    mkdir -p "$fw/Frameworks"
    # bash 3.2 (macOS) treats an empty array as unset under set -u.
    $cc -O2 -std=c11 -w -fPIC -fvisibility=hidden "${arch[@]}" \
      ${sysroot[@]+"${sysroot[@]}"} \
      -dynamiclib -install_name @rpath/EntoliMedia.framework/EntoliMedia \
      -Wl,-rpath,@loader_path/Frameworks \
      -Wl,-exported_symbols_list,"$here/shim/exports.txt" \
      "${defs[@]}" "${inc[@]}" "${sources[@]}" \
      "$pdfium/lib/libpdfium.a" "${magick_libs[@]}" \
      -L"$ffmpeg/lib" -lavcodec -lavformat -lavutil -lswscale -lswresample \
      -lc++ -lm "${frameworks[@]}" \
      -o "$fw/EntoliMedia"
    strip -x "$fw/EntoliMedia"
    cp -a "$ffmpeg/lib"/*.dylib "$fw/Frameworks/"
    cat > "$fw/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>io.byterepair.entoli.media</string>
  <key>CFBundleName</key><string>EntoliMedia</string>
  <key>CFBundleExecutable</key><string>EntoliMedia</string>
  <key>CFBundlePackageType</key><string>FMWK</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  $plist_min
</dict>
</plist>
EOF
    xcframework "$target"
    ;;

  *)
    echo "unknown target: $target" >&2
    exit 2
    ;;
esac

echo "==> staged $target in $stage"
