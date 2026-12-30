#!/usr/bin/env bash
# Downloads TinyASR's shared library for one or more targets (android-arm64,
# android-arm, android-x64, macos-arm64, linux-x64, win-x64) from the
# ByteRepair/tinyasr release pinned in versions.sh, verified against its
# sha256, staging each in build/tinyasr/<target>/.
set -euo pipefail

targets=("$@")
if [ ${#targets[@]} -eq 0 ]; then
  echo "usage: fetch.sh <target> [<target>...]" >&2
  exit 2
fi

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root=$(cd "$here/../.." && pwd)
# shellcheck source=versions.sh
. "$here/versions.sh"
# shellcheck source=../fetch.sh
. "$root/tool/fetch.sh"

library_for() {
  case $1 in
    macos-*) echo libtinyasr.dylib ;;
    win-*)   echo tinyasr.dll ;;
    android-*|linux-*) echo libtinyasr.so ;;
    *) echo "unknown target: $1" >&2; exit 2 ;;
  esac
}

for target in "${targets[@]}"; do
  lib=$(library_for "$target")
  sha=$(tinyasr_sha256 "$target")
  work=$root/build/tinyasr/$target
  rm -rf "$work"
  mkdir -p "$work"
  fetch "https://github.com/ByteRepair/tinyasr/releases/download/$TINYASR_TAG/$target-$lib" "$lib" "$sha"
  echo "staged $work/$lib from $TINYASR_TAG"
done
