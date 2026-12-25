#!/usr/bin/env bash
# Checks an Apple app carries the bundled media framework: its binary, its
# FFmpeg dylibs, a valid signature (not left ad-hoc by the export) and the
# framework's own seal.
#
#   tool/apple/check-media.sh build/macos/Build/Products/Release/Entoli.app/Contents
set -euo pipefail
app=${1:?usage: check-media.sh <bundle or Contents>}
fw="$app/Frameworks/EntoliMedia.framework"
test -f "$fw/EntoliMedia"
dylib="$(find "$fw/Frameworks" -name 'libavcodec.*.dylib' -type f | head -1)"
[ -n "$dylib" ] || {
  echo "::error::The app has no EntoliMedia FFmpeg dylibs"
  exit 1
}
codesign --verify --deep --strict "$fw"
if codesign -dv "$dylib" 2>&1 | grep -q "Signature=adhoc"; then
  echo "::error::The app left EntoliMedia's FFmpeg dylib ad-hoc signed"
  exit 1
fi
