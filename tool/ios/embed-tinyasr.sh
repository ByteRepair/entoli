#!/bin/sh
# Copies this platform's slice of tinyasr.xcframework, staged by
# `tool/tinyasr/fetch.sh ios`, into the app's Frameworks. Run by a Runner build
# phase rather than linked, so a build without the stage goes on and the
# TinyASR voice models are hidden.
set -eu

stage="$PROJECT_DIR/../build/tinyasr/ios/tinyasr.xcframework"
case "$PLATFORM_NAME" in
  iphonesimulator) slice=ios-arm64-simulator ;;
  *) slice=ios-arm64 ;;
esac
fw="$stage/$slice/tinyasr.framework"
dest="$TARGET_BUILD_DIR/$WRAPPER_NAME/Frameworks"

# First, so an incremental build without the stage drops an earlier copy.
rm -rf "$dest/tinyasr.framework"
if [ ! -d "$fw" ]; then
  echo "note: no $fw; building without TinyASR"
  exit 0
fi

mkdir -p "$dest"
cp -R "$fw" "$dest/"
# Signed here because a script copy is not an Embed Frameworks copy; the ipa
# export re-signs it with the distribution identity.
codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" "$dest/tinyasr.framework"
