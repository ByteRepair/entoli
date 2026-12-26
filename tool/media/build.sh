#!/usr/bin/env bash
# Builds the media shim for one or more targets (android-arm64, ios-device-arm64,
# ios-simulator-arm64, macos-arm64, linux-x64, win-x64) against the pinned
# PDFium, FFmpeg and ImageMagick archives, staging each in build/media/<target>.
set -euo pipefail

targets=("$@")
if [ ${#targets[@]} -eq 0 ]; then
  echo "usage: build.sh <target> [<target>...]" >&2
  exit 2
fi

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root=$(cd "$here/../.." && pwd)
source "$here/versions.sh"
source "$root/tool/fetch.sh"

work=${WORK_DIR:-$here/build}

sha_for() {
  local prefix=$1 target=$2 name
  name=$(printf '%s' "$target" | tr 'a-z-' 'A-Z_')
  eval "printf '%s' \"\${${prefix}_SHA256_${name}}\""
}

unpack() {
  local file=$1 dest=$2 marker=$3
  [ -e "$dest/$marker" ] && return
  rm -rf "$dest"
  mkdir -p "$dest"
  tar -C "$dest" -xf "$file"
}

# Compiles the shim's C sources with [cc] into [dir], leaving the objects in
# the array [compiled]; any further arguments are extra compiler flags.
compile_objects() {
  local cc=$1 dir=$2 src obj
  shift 2
  compiled=()
  mkdir -p "$dir"
  for src in "${sources[@]}"; do
    obj="$dir/$(basename "${src%.c}").o"
    $cc -O2 -fPIC -fvisibility=hidden -std=c11 -w "$@" "${defs[@]}" "${inc[@]}" \
      -c "$src" -o "$obj"
    compiled+=("$obj")
  done
}

# Compiles the shim as C and links it with [cxx]: PDFium and ImageMagick are C++,
# and a C driver links no C++ runtime.
build_shared() {
  local cc=$1 cxx=$2 out=$3 libs=("${@:4}")
  compile_objects "$cc" "$work/objects/$target"
  $cxx -O2 -shared "${compiled[@]}" -o "$out" "${libs[@]}"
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

mkdir -p "$work/src" "$work/yyjson"
cd "$work"

# ImageMagick was built with quantum depth 16 and no HDRI (repos/imagemagick);
# its headers refuse to compile without the matching defines. It was also built
# static, which on Windows its headers take from _LIB: without it mingw's own
# _DLL and _MT make them call the library dllimport.
defs=(-DMAGICKCORE_QUANTUM_DEPTH=16 -DMAGICKCORE_HDRI_ENABLE=0 -D_LIB)
sources=(
  "$here/shim/entoli_media.c"
  "$work/yyjson/yyjson.c"
  "$here/shim/pdf.c"
  "$here/shim/media.c"
  "$here/shim/image.c"
)
echo "==> fetching yyjson"
fetch "$YYJSON_URL" "yyjson-$YYJSON_VERSION.tar.gz" "$YYJSON_SHA256"
unpack "yyjson-$YYJSON_VERSION.tar.gz" "src/yyjson" \
  "yyjson-$YYJSON_VERSION/src/yyjson.h"
cp "src/yyjson/yyjson-$YYJSON_VERSION/src/yyjson.h" "yyjson/yyjson.h"
cp "src/yyjson/yyjson-$YYJSON_VERSION/src/yyjson.c" "yyjson/yyjson.c"

for target in "${targets[@]}"; do
  case $target in
    android-arm64|linux-x64)                          host=linux ;;
    ios-device-arm64|ios-simulator-arm64|macos-arm64) host=mac ;;
    win-x64)                                          host=win ;;
    *) echo "unknown target: $target" >&2; exit 2 ;;
  esac

  here_host=$(host_os)
  if [ "$here_host" != "$host" ]; then
    echo "$target builds on $host, not $here_host" >&2
    exit 2
  fi

  stage=${MEDIA_STAGE_DIR:-$root/build/media}/$target

  echo "==> fetching $target's libraries"
  fetch "$PDFIUM_URL/pdfium-$target.tar.gz" "pdfium-$target.tar.gz" \
    "$(sha_for PDFIUM "$target")"
  fetch "$FFMPEG_URL/ffmpeg-$target.tar.gz" "ffmpeg-$target.tar.gz" \
    "$(sha_for FFMPEG "$target")"
  fetch "$IMAGEMAGICK_URL/imagemagick-$target.tar.gz" \
    "imagemagick-$target.tar.gz" "$(sha_for IMAGEMAGICK "$target")"

  unpack "pdfium-$target.tar.gz" "src/pdfium-$target" "manifest.json"
  unpack "ffmpeg-$target.tar.gz" "src/ffmpeg-$target" "manifest.json"
  unpack "imagemagick-$target.tar.gz" "src/imagemagick-$target" "manifest.json"

  pdfium=$work/src/pdfium-$target
  ffmpeg=$work/src/ffmpeg-$target
  magick=$work/src/imagemagick-$target

  inc=(
    -I "$here/shim"
    -I "$work/yyjson"
    -I "$pdfium/include"
    -I "$ffmpeg/include"
    -I "$magick/include/ImageMagick-7"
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

  # FFmpeg ships as separate shared libraries; every target links these.
  ffmpeg_libs=(-L"$ffmpeg/lib" -lavcodec -lavformat -lavutil -lswscale -lswresample)


  case $target in
    linux-x64)
      echo "==> linking libentoli_media.so (linux-x64)"
      build_shared cc c++ "$stage/libentoli_media.so" \
        -Wl,--version-script,"$here/shim/exports.map" \
        -Wl,-soname,libentoli_media.so -Wl,-rpath,'$ORIGIN' \
        -Wl,--no-undefined -static-libstdc++ -static-libgcc \
        "$pdfium/lib/libpdfium.a" "${magick_libs[@]}" "${ffmpeg_libs[@]}" \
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
      build_shared "$cc" "$cxx" "$stage/libentoli_media.so" \
        -Wl,--version-script,"$here/shim/exports.map" \
        -Wl,-soname,libentoli_media.so \
        -Wl,--no-undefined -Wl,-z,max-page-size=16384 -static-libstdc++ \
        "$pdfium/lib/libpdfium.a" "${magick_libs[@]}" "${ffmpeg_libs[@]}" \
        -lm -llog
      "$tc/bin/llvm-strip" --strip-unneeded "$stage/libentoli_media.so"
      cp -a "$ffmpeg/lib"/lib*.so* "$stage/"
      ;;

    win-x64)
      echo "==> linking entoli_media.dll (win-x64)"
      # PDFium's Windows archive is MSVC-ABI, so it is a DLL and the shim meets
      # it across the C API, as it meets FFmpeg's DLLs; its import is resolved
      # from the DLL itself. ImageMagick's URL coder calls urlmon, which its
      # own Windows build links and the shim therefore has to.
      build_shared gcc g++ "$stage/entoli_media.dll" \
        -Wl,--exclude-all-symbols -Wl,--out-implib,"$work/entoli_media.dll.a" \
        -static-libstdc++ -static-libgcc \
        "$pdfium/bin/pdfium.dll" "${magick_libs[@]}" "${ffmpeg_libs[@]}" \
        -lurlmon -lm -lpthread
      strip --strip-unneeded "$stage/entoli_media.dll"
      cp -a "$ffmpeg/bin"/*.dll "$pdfium/bin/pdfium.dll" "$stage/"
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
        # macOS lets a framework nest FFmpeg's dylibs; the App Store rejects
        # that on iOS, so the iOS slices link the static archives instead.
        ffmpeg_shared=1
        rpath=(-Wl,-rpath,@loader_path/Frameworks)
        extra_libs=()
      else
        sdk=iphoneos
        sim=""
        if [ "$target" = ios-simulator-arm64 ]; then
          sdk=iphonesimulator
          sim="-simulator"
        fi
        cc=$(xcrun --sdk "$sdk" -f clang)
        sysroot=(-isysroot "$(xcrun --sdk "$sdk" --show-sdk-path)")
        arch=(-arch arm64 -target "arm64-apple-ios26.0$sim")
        frameworks=(-framework Foundation -framework CoreFoundation
          -framework CoreGraphics -framework CoreText -framework ImageIO
          -framework UIKit -framework MobileCoreServices -framework Security
          -framework VideoToolbox -framework CoreMedia -framework CoreVideo)
        plist_min='<key>MinimumOSVersion</key><string>26.0</string>'
        ffmpeg_shared=
        rpath=()
        ffmpeg_libs=("$ffmpeg/lib/libavformat.a" "$ffmpeg/lib/libavcodec.a" \
          "$ffmpeg/lib/libswscale.a" "$ffmpeg/lib/libswresample.a" \
          "$ffmpeg/lib/libavutil.a")
        extra_libs=(-lz)
      fi
      echo "==> building EntoliMedia.framework ($target)"
      fw=$stage/EntoliMedia.framework
      # macOS frameworks are versioned bundles: its binary and Info.plist live
      # under Versions/A, with the names at the framework's root as symlinks.
      # Xcode refuses a shallow one there; iOS takes either, and a shallow
      # bundle is what its frameworks are.
      if [ "$target" = macos-arm64 ]; then
        contents=$fw/Versions/A
        versioned=1
      else
        contents=$fw
        versioned=
      fi
      mkdir -p "$contents"
      if [ -n "$ffmpeg_shared" ]; then mkdir -p "$contents/Frameworks"; fi
      # bash 3.2 (macOS) treats an empty array as unset under set -u.
      compile_objects "$cc" "$work/objects/$target" "${arch[@]}" \
        ${sysroot[@]+"${sysroot[@]}"}
      $cc -dynamiclib -install_name @rpath/EntoliMedia.framework/EntoliMedia \
        ${rpath[@]+"${rpath[@]}"} \
        -Wl,-exported_symbols_list,"$here/shim/exports.txt" \
        "${arch[@]}" ${sysroot[@]+"${sysroot[@]}"} \
        "${compiled[@]}" "$pdfium/lib/libpdfium.a" "${magick_libs[@]}" \
        "${ffmpeg_libs[@]}" -lc++ -lm ${extra_libs[@]+"${extra_libs[@]}"} \
        "${frameworks[@]}" \
        -o "$contents/EntoliMedia"
      strip -x "$contents/EntoliMedia"
      if [ -n "$ffmpeg_shared" ]; then cp -a "$ffmpeg/lib"/*.dylib "$contents/Frameworks/"; fi
      plist=$contents/Info.plist
      if [ -n "$versioned" ]; then
        mkdir -p "$contents/Resources"
        plist=$contents/Resources/Info.plist
      fi
      cat > "$plist" <<EOF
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
      if [ -n "$versioned" ]; then
        ln -sfn A "$fw/Versions/Current"
        ln -sfn Versions/Current/EntoliMedia "$fw/EntoliMedia"
        ln -sfn Versions/Current/Resources "$fw/Resources"
        ln -sfn Versions/Current/Frameworks "$fw/Frameworks"
      fi
      ;;
  esac

  echo "==> staged $target in $stage"
done

if [ "$(host_os)" = mac ]; then
  xcframework
fi
