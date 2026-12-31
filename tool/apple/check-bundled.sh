#!/usr/bin/env bash
# Checks an Apple app carries its bundled native libraries, signed by the
# release identity rather than left ad-hoc by the export: the media framework
# with its own seal and, on macOS, its nested FFmpeg dylibs and TinyASR. The
# iOS slice links FFmpeg statically and ships no TinyASR.
#
#   tool/apple/check-bundled.sh build/macos/Build/Products/Release/Entoli.app/Contents
set -euo pipefail
app=${1:?usage: check-bundled.sh <bundle or Contents>}

not_adhoc() {
  # Captured, not piped into `grep -q`: under pipefail the early exit can
  # leave codesign dead of SIGPIPE and the check passes on a signed failure.
  local sig
  sig="$(codesign -dv "$1" 2>&1)"
  case $sig in
    *Signature=adhoc*)
      echo "::error::The app left ${1##*/} ad-hoc signed"
      exit 1
      ;;
  esac
}

fw="$app/Frameworks/EntoliMedia.framework"
[ -f "$fw/EntoliMedia" ] || {
  echo "::error::The app has no EntoliMedia framework binary"
  exit 1
}
codesign --verify --deep --strict "$fw"
[ -d "$app/MacOS" ] || exit 0

# macOS frameworks are versioned, so the root Frameworks is a symlink into
# Versions/A; find does not descend a symlink it is handed without -L.
dylib="$(find -L "$fw/Frameworks" -name 'libavcodec.*.dylib' -type f -print -quit 2>/dev/null || true)"
[ -n "$dylib" ] || {
  echo "::error::The app has no EntoliMedia FFmpeg dylibs"
  exit 1
}
for dylib in "$fw"/Frameworks/*.dylib; do
  not_adhoc "$dylib"
done

lib="$app/Frameworks/libtinyasr.dylib"
[ -f "$lib" ] || {
  echo "::error::The app has no libtinyasr.dylib"
  exit 1
}
not_adhoc "$lib"
