#!/bin/sh
# Copies libtinyasr.dylib, staged by `tool/tinyasr/build.sh macos-arm64`, into
# the app's Frameworks, where the app and the model host both find it. Run by
# the Runner target's last build phase. Without the stage the build goes on
# and the TinyASR voice models are hidden.
set -eu

lib="$PROJECT_DIR/../build/tinyasr/macos-arm64/libtinyasr.dylib"
dest="$TARGET_BUILD_DIR/$WRAPPER_NAME/Contents/Frameworks"

if [ ! -f "$lib" ]; then
  echo "note: no $lib; building without TinyASR"
  exit 0
fi

mkdir -p "$dest"
cp "$lib" "$dest/"
# Signed here because a script copy is not an Embed Frameworks copy; the DMG
# re-signs it with the release identity.
codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" "$dest/libtinyasr.dylib"
