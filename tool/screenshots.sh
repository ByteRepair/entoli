#!/usr/bin/env bash
# Store screenshots: the app drawn at each store's sizes over a mock data
# directory. PNGs land in dist/screenshots/<store>/<device>/, and each
# device's data directory in build/screenshots/data/<device>/, which the real
# app opens with ENTOLI_CONFIG=<it>.
#
#   tool/screenshots.sh            every device
#   tool/screenshots.sh iphone-6.9 one of: phone tablet-7 tablet-10
#                                  iphone-6.9 iphone-6.3 ipad-13 mac desktop
set -euo pipefail
cd "$(dirname "$0")/.."

out="$PWD/dist/screenshots"
data="$PWD/build/screenshots/data"
# One device's run overwrites its own files and leaves the others'; each test
# is named <store>/<device>/<screen>.
filter=()
if [[ -z "${1:-}" ]]; then
  /bin/rm -rf "$out" "$data"
elif [[ " phone tablet-7 tablet-10 iphone-6.9 iphone-6.3 ipad-13 mac desktop " == *" $1 "* ]]; then
  filter=(--plain-name "/$1/")
else
  sed -n '2,9p' "$0" >&2
  exit 64
fi

(cd packages/entoli_app &&
  flutter test test/screenshots/store_screenshots.dart ${filter[@]+"${filter[@]}"} \
    --dart-define=SCREENSHOTS_OUT="$out" \
    --dart-define=SCREENSHOTS_DATA="$data")

echo "Screenshots in $out"
