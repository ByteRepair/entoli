#!/usr/bin/env bash
# Checks an Apple app carries the bundled media framework: its binary, its own
# seal, and on macOS the nested FFmpeg dylibs with their signature (not left
# ad-hoc by the export). The iOS slice links FFmpeg statically, so it carries
# no nested dylibs.
#
#   tool/apple/check-media.sh build/macos/Build/Products/Release/Entoli.app/Contents
set -euo pipefail
app=${1:?usage: check-media.sh <bundle or Contents>}
fw="$app/Frameworks/EntoliMedia.framework"
[ -f "$fw/EntoliMedia" ] || {
  echo "::error::The app has no EntoliMedia framework binary"
  exit 1
}
codesign --verify --deep --strict "$fw"
[ -d "$fw/Frameworks" ] || exit 0
# macOS frameworks are versioned, so the root Frameworks is a symlink into
# Versions/A; find does not descend a symlink it is handed without -L.
dylib="$(find -L "$fw/Frameworks" -name 'libavcodec.*.dylib' -type f -print -quit)"
[ -n "$dylib" ] || {
  echo "::error::The app has no EntoliMedia FFmpeg dylibs"
  exit 1
}
for dylib in "$fw"/Frameworks/*.dylib; do
  # Captured, not piped into `grep -q`: under pipefail the early exit can
  # leave codesign dead of SIGPIPE and the check passes on a signed failure.
  sig="$(codesign -dv "$dylib" 2>&1)"
  case $sig in
    *Signature=adhoc*)
      echo "::error::The app left ${dylib##*/} ad-hoc signed"
      exit 1
      ;;
  esac
done
