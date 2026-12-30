#!/usr/bin/env bash
# Downloads TinyASR's shared library for one or more targets (android-arm64,
# android-arm, android-x64, macos-arm64, linux-x64, win-x64) from the latest
# ByteRepair/tinyasr release, staging each in build/tinyasr/<target>/.
# Wants `gh`, signed in or given GH_TOKEN.
set -euo pipefail

targets=("$@")
if [ ${#targets[@]} -eq 0 ]; then
  echo "usage: fetch.sh <target> [<target>...]" >&2
  exit 2
fi

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
repo=ByteRepair/tinyasr

library_for() {
  case $1 in
    macos-*) echo libtinyasr.dylib ;;
    win-*)   echo tinyasr.dll ;;
    android-*|linux-*) echo libtinyasr.so ;;
    *) echo "unknown target: $1" >&2; exit 2 ;;
  esac
}

# The newest release of the API the binding speaks: a later API's library is
# one the app refuses.
api=$(sed -n 's/.*apiVersion = \([0-9]*\);.*/\1/p' \
  "$root/packages/entoli_tinyasr/lib/src/library.dart")
tag=${TINYASR_RELEASE:-$(gh release list -R "$repo" --json tagName \
  --jq "[.[].tagName | select(startswith(\"api$api-\"))][0]")}
if [ -z "$tag" ]; then
  echo "::error::no ByteRepair/tinyasr release for API $api" >&2
  exit 1
fi
for target in "${targets[@]}"; do
  lib=$(library_for "$target")
  stage=$root/build/tinyasr/$target
  rm -rf "$stage"
  mkdir -p "$stage"
  gh release download "$tag" -R "$repo" -p "$target-$lib" -O "$stage/$lib"
  echo "staged $stage/$lib from $tag"
done
