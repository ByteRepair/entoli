#!/usr/bin/env bash
# Builds TinyASR's C API as a shared library for one or more targets
# (android-arm64, android-arm, android-x64, macos-arm64, linux-x64, win-x64),
# staging each in build/tinyasr/<target>/. Android wants ANDROID_NDK_ROOT.
set -euo pipefail

targets=("$@")
if [ ${#targets[@]} -eq 0 ]; then
  echo "usage: build.sh <target> [<target>...]" >&2
  exit 2
fi

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root=$(cd "$here/../.." && pwd)
source "$here/versions.sh"

work=${WORK_DIR:-$here/build}
src=$work/tinyasr

# The repository carries every pack, about 2 GB: blobless and sparse, so only
# the sources are fetched.
if [ "$(git -C "$src" rev-parse HEAD 2>/dev/null)" != "$TINYASR_COMMIT" ]; then
  rm -rf "$src"
  git clone --quiet --filter=blob:none --no-checkout "$TINYASR_REPO" "$src"
  git -C "$src" sparse-checkout set --no-cone /Cargo.toml /LICENSE /src/ /include/
  git -C "$src" checkout --quiet "$TINYASR_COMMIT"
fi

triple_for() {
  case $1 in
    android-arm64) echo aarch64-linux-android ;;
    android-arm)   echo armv7-linux-androideabi ;;
    android-x64)   echo x86_64-linux-android ;;
    macos-arm64)   echo aarch64-apple-darwin ;;
    linux-x64)     echo x86_64-unknown-linux-gnu ;;
    win-x64)       echo x86_64-pc-windows-msvc ;;
    *) echo "unknown target: $1" >&2; exit 2 ;;
  esac
}

library_for() {
  case $1 in
    macos-*) echo libtinyasr.dylib ;;
    win-*)   echo tinyasr.dll ;;
    *)       echo libtinyasr.so ;;
  esac
}

triples=()
for target in "${targets[@]}"; do triples+=("$(triple_for "$target")"); done
rustup toolchain install "$RUST_TOOLCHAIN" --profile minimal \
  --target "${triples[@]}" --no-self-update
cargo=(cargo "+$RUST_TOOLCHAIN")

for target in "${targets[@]}"; do
  triple=$(triple_for "$target")
  lib=$(library_for "$target")
  flags=()
  case $target in
    android-*)
      ndk=${ANDROID_NDK_ROOT:?ANDROID_NDK_ROOT must point at an NDK}
      host=$(uname -s | tr '[:upper:]' '[:lower:]')-x86_64
      clang=${triple/armv7/armv7a}
      linker=$ndk/toolchains/llvm/prebuilt/$host/bin/$clang$ANDROID_API-clang
      export "CARGO_TARGET_$(printf '%s' "$triple" | tr 'a-z-' 'A-Z_')_LINKER=$linker"
      # Android 15 devices may use 16 KB pages, and refuse a library aligned
      # for 4 KB.
      flags+=(-C "link-arg=-Wl,-z,max-page-size=16384")
      ;;
    macos-*)
      export MACOSX_DEPLOYMENT_TARGET
      flags+=(-C "link-arg=-Wl,-install_name,@rpath/libtinyasr.dylib")
      ;;
    win-*)
      # No VC++ redistributable to depend on.
      flags+=(-C target-feature=+crt-static)
      ;;
  esac
  # Upstream builds a staticlib alone; FFI wants a shared library.
  # No --locked: upstream has no dependencies and commits no Cargo.lock.
  (cd "$src" && "${cargo[@]}" rustc --quiet --release \
    --features c-api --crate-type cdylib --target "$triple" \
    --config profile.release.strip=true -- ${flags[@]+"${flags[@]}"})
  stage=$root/build/tinyasr/$target
  rm -rf "$stage"
  mkdir -p "$stage"
  cp "$src/target/$triple/release/$lib" "$stage/"
  echo "staged $stage/$lib"
done
