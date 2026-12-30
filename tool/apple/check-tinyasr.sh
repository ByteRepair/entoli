#!/usr/bin/env bash
# Checks a macOS app carries libtinyasr.dylib, signed by the release identity
# rather than left ad-hoc.
#
#   tool/apple/check-tinyasr.sh build/macos/Build/Products/Release/Entoli.app/Contents
set -euo pipefail
app=${1:?usage: check-tinyasr.sh <Contents>}
lib="$app/Frameworks/libtinyasr.dylib"
[ -f "$lib" ] || {
  echo "::error::The app has no libtinyasr.dylib"
  exit 1
}
# Captured, not piped into `grep -q`: see check-media.sh.
sig="$(codesign -dv "$lib" 2>&1)"
case $sig in
  *Signature=adhoc*)
    echo "::error::The app left libtinyasr.dylib ad-hoc signed"
    exit 1
    ;;
esac
