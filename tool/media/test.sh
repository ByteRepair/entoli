#!/usr/bin/env bash
# Smoke-tests the media shim on this host: builds the host target, links
# tool/media/test.c against it and runs every operation over the inputs the
# test writes itself. With no argument it picks the host target.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root=$(cd "$here/../.." && pwd)
source "$here/versions.sh"

target=${1:-$(host_target)}
if [ -z "$target" ]; then
  echo "no host target for $(uname -s)" >&2
  exit 2
fi

"$here/build.sh" "$target"

stage=$root/build/media/$target
work=${TEST_DIR:-$root/build/media/test-$target}
rm -rf "$work"
mkdir -p "$work"
cd "$work"

case $target in
  linux-x64)
    cc -O2 -std=c11 -I "$here/shim" "$here/test.c" -L"$stage" -lentoli_media -Wl,-rpath,"$stage" -o media-test ;;
  macos-arm64)
    cc -O2 -std=c11 -I "$here/shim" "$here/test.c" -F "$stage" -framework EntoliMedia -Wl,-rpath,"$stage" -o media-test ;;
  win-x64)
    gcc -O2 -std=c11 -I "$here/shim" "$here/test.c" -L"${WORK_DIR:-$here/build}" -lentoli_media -o media-test.exe
    cp -a "$stage"/*.dll "$work/" ;;
  *)
    echo "$target is not a host target; only linux-x64, macos-arm64 and win-x64 can run the test" >&2
    exit 2 ;;
esac

if [ "$target" = win-x64 ]; then ./media-test.exe; else ./media-test; fi
