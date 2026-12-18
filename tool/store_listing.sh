#!/usr/bin/env bash
# Store listing images: each of tool/screenshots.sh's PNGs framed beside its
# caption (captions in packages/entoli_app/test/screenshots/store_listing.dart),
# at the store's size, into dist/store-listing/<store>/<device>/. Run
# tool/screenshots.sh first; the screenshots themselves are left as they are.
set -euo pipefail
cd "$(dirname "$0")/.."

shots="$PWD/dist/screenshots"
out="$PWD/dist/store-listing"
if [[ ! -d "$shots" ]]; then
  echo "No screenshots in $shots: run tool/screenshots.sh first." >&2
  exit 1
fi
/bin/rm -rf "$out"

(cd packages/entoli_app &&
  flutter test test/screenshots/store_listing.dart \
    --dart-define=SCREENSHOTS_IN="$shots" \
    --dart-define=LISTING_OUT="$out")

echo "Listing images in $out"
