#!/usr/bin/env bash
# Builds the iSH emulator core and the FFI bridge as a static library for iOS,
# producing an XCFramework the app links. iSH runs the whole guest in-process
# (see ios/AGENTS.md), so this is a library, not an executable the app spawns.
#
# The core is ios-linuxkit: iSH with an AArch64 guest on its threaded-code
# interpreter, built without its native JIT, which iOS would not let run.
#
#   tool/ios/ish/build.sh
#
# Needs macOS and Xcode (xcrun, the iOS SDK) plus LLVM's clang and lld for the
# guest's vdso (brew install llvm lld; the script says so if they are missing).
# Produces, in dist/:
#   IshCore.xcframework  — the emulator core + the bridge, device and sim.
#
# Not run by the app build, the way tool/android/build.sh is not: without it an
# iOS build has no emulator to link. See "The iSH driver" in ios/AGENTS.md.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
src="$here/src"
bridge="$here/ish_bridge.c"
work=${WORK_DIR:-$here/build}
out=${OUT_DIR:-$here/dist}

# Ensure the iSH submodule is checked out. A contributor or CI that cloned
# without --recurse-submodules has an empty src/ here; init it shallowly so
# the build is self-contained the way tool/android/build.sh is for Android.
if [ ! -f "$src/kernel/calls.h" ]; then
    git -C "$here" submodule update --init --recursive --depth 1 -- src
fi
if [ ! -f "$src/kernel/calls.h" ]; then
    echo "iSH source is not present. Run 'git submodule update --init --recursive' from the repo root." >&2
    exit 1
fi

# The source files src/meson.build's `src` list names for a darwin host.
kernel_src=(
  kernel/init.c kernel/errno.c kernel/calls.c kernel/arch/arm64/calls.c
  kernel/memory.c kernel/user.c kernel/vdso.c kernel/task.c kernel/group.c
  kernel/log.c kernel/fork.c kernel/exec.c kernel/exit.c kernel/time.c
  kernel/mmap.c kernel/memory_policy.c kernel/uname.c kernel/tls.c
  kernel/futex.c kernel/getset.c kernel/signal.c kernel/resource.c
  kernel/random.c kernel/misc.c kernel/eventfd.c kernel/pidfd.c
  kernel/inotify.c kernel/ipc.c kernel/ptrace.c kernel/native_offload.c
  kernel/native_fs.c kernel/native_cancel.c kernel/native_io.c kernel/fs.c
  kernel/fs_info.c fs/mount.c fs/fd.c fs/inode.c fs/stat.c fs/dir.c
  fs/generic.c fs/path.c fs/real.c fs/fake.c fs/proc.c fs/proc/entry.c
  fs/proc/ish.c fs/proc/net.c fs/proc/root.c fs/proc/pid.c fs/dyndev.c
  fs/adhoc.c fs/sock.c fs/netlink.c fs/pipe.c fs/sockrestart.c fs/lock.c
  fs/dev.c fs/mem.c fs/tty.c fs/tty-real.c fs/pty.c fs/tmp.c fs/poll.c
  kernel/poll.c kernel/epoll.c util/timer.c util/sync.c util/fifo.c
  util/fchdir.c platform/darwin.c
)

# The fakefs backend (SQLite-backed rootfs) is a separate lib in the meson
# build; we compile it in directly.
fakefs_src=(fs/fake-db.c fs/fake-migrate.c fs/fake-rebuild.c)

# The rootfs unpack tool. iSH's tools/fakefsify converts a tarball to fakefs
# in-process; the bridge's ish_fakefsify wraps it. Needs libarchive (iSH's
# deps/libarchive submodule) compiled in beside it: iSH's own build links the
# system libarchive on the Mac, which iOS does not ship, so the sources come
# along — the xcodeproj in deps/ builds exactly this set with HAVE_CONFIG_H
# and the config.h at deps/.
libarchive_src=()
while IFS= read -r f; do
  libarchive_src+=("deps/libarchive/libarchive/$f")
done < <(cd "$src/deps/libarchive/libarchive" && ls *.c)
# What the bridge's ish_fakefsify wraps is tools/fakefs.c's fakefs_import;
# fakefsify.c itself is the CLI's main(), which collides with the app's, so
# it stays out.
fakefsify_src=(tools/fakefs.c)

# The interpreter (asbestos) is hand-written assembly gadgets per host arch.
# The iOS device and the simulator are both arm64, and they are the only slices
# built. bits.S is left out: nothing uses it, and it defines gadgets math.S
# also does, which a force-loaded library cannot.
gadgets=asbestos/guest-arm64/gadgets-aarch64
emu_src=(
  emu/tlb.c emu/arch/arm64/fpu.c
  asbestos/asbestos.c asbestos/helpers.c
  asbestos/guest-arm64/gen.c asbestos/guest-arm64/crypto_helpers.c
  platform/native_fault.c platform/native_fault_app.c
  "$gadgets/entry.S" "$gadgets/memory.S" "$gadgets/control.S"
  "$gadgets/math.S" "$gadgets/crypto.S"
)

# Flags shared across every target. iSH's meson build sets c_std=gnu11 and
# -Wno-switch; LOG_HANDLER_DPRINTF is the handler the default options pick.
common_cflags=(
  -std=gnu11 -Wno-switch -Wno-implicit-fallthrough
  -DLOG_HANDLER_DPRINTF=1 -DENGINE_ASBESTOS=1 -DGUEST_ARM64=1
  -D_XOPEN_SOURCE=700 -D_DARWIN_C_SOURCE
  -I"$src"
)

# cpu-offsets.h is generated, not checked in: meson builds it from
# asbestos/offsets.c via tools/staticdefine.sh before anything that includes
# gadgets-generic.h compiles. Same recipe here: compile with the header that
# prints the offsets, then sed the .ascii directives into #defines.
gen_offsets() {
  local sdk=$1 target=$2 outname=$3
  local destdir="$work/offsets-$outname"
  mkdir -p "$destdir"
  local sdkroot; sdkroot=$(xcrun --sdk "$sdk" --show-sdk-path)
  clang -S "${common_cflags[@]}" -isysroot "$sdkroot" -target "$target" -O2 \
    -MD -MF "$destdir/cpu-offsets.h.d" -MQ "$destdir/cpu-offsets.h" \
    "$src/asbestos/offsets.c" -include "$src/tools/staticdefine.h" -o - |
  sed -ne 's:^[[:space:]]*\.ascii[[:space:]]*"\(.*\)".*:\1:;
           /^->/{s:->#\(.*\):/* \1 */:;
           s:^->\([^ ]*\) [\$$#]*\([^ ]*\) \(.*\):#define \1 \2 /* \3 */:;
           s:->::; p;}' > "$destdir/cpu-offsets.h"
}

# The vdso is an AArch64 Linux ELF shared library the kernel .incbin's. It
# needs a clang with that target and lld: LLVM's, not Xcode's.
build_vdso() {
  local outelf="$work/libvdso.so.elf"
  mkdir -p "$work"
  local vdso_cc=""
  for candidate in /opt/homebrew/opt/llvm/bin/clang /usr/local/opt/llvm/bin/clang clang; do
    if "$candidate" -target aarch64-linux-gnu -fuse-ld=lld -shared -nostdlib \
        -x c /dev/null -o /dev/null 2>/dev/null; then
      vdso_cc=$candidate
      break
    fi
  done
  if [ -z "$vdso_cc" ]; then
    echo "Could not find a clang that links for aarch64-linux-gnu." >&2
    echo "Install LLVM and lld (brew install llvm lld)." >&2
    exit 1
  fi
  "$vdso_cc" -target aarch64-linux-gnu -fuse-ld=lld \
    -o "$outelf" "$src/vdso/arm64/vdso.S" "$src/vdso/arm64/vdso.c" \
    -nostdlib -Wl,-T,"$src/vdso/arm64/vdso.lds" -Wl,--hash-style,sysv \
    -shared -fPIC -ffreestanding
}

build_vdso

# The flags every slice's objects are compiled with: the common ones, the
# SDK, the target triple, and the include paths libarchive and the vdso need.
slice_cflags() {
  local sdk=$1 target=$2 outname=$3
  local sdkroot; sdkroot=$(xcrun --sdk "$sdk" --show-sdk-path)
  printf '%s\n' "${common_cflags[@]}" \
    -isysroot "$sdkroot" -target "$target" -fPIC -O2 -g \
    -I"$work/offsets-$outname" -I"$work" \
    -DHAVE_CONFIG_H -I"$src/deps" -I"$src/deps/libarchive/libarchive"
}

# The kernel + fakefs + libarchive + fakefsify + asbestos + the bridge, one
# static lib per slice.
build_lib() {
  local sdk=$1 outname=$2 target=$3
  local destdir="$work/$outname"
  mkdir -p "$destdir"
  local -a cflags; cflags=($(slice_cflags "$sdk" "$target" "$outname"))
  local objs=()
  local srcs=("${kernel_src[@]}" "${fakefs_src[@]}" "${libarchive_src[@]}"
    "${fakefsify_src[@]}" "${emu_src[@]}" "$bridge")
  for f in "${srcs[@]}"; do
    local path="$src/$f"
    [[ "$f" == "$bridge" ]] && path=$bridge
    local obj="$destdir/${f//\//_}.o"
    cc "${cflags[@]}" -c "$path" -o "$obj"
    objs+=("$obj")
  done
  libtool -static -o "$out/libishcore_$outname.a" "${objs[@]}"
}

rm -rf "$out"
mkdir -p "$out"

# Device (arm64) and simulator (arm64).
gen_offsets iphoneos arm64-apple-ios14.0 device
build_lib iphoneos device arm64-apple-ios14.0

gen_offsets iphonesimulator arm64-apple-ios14.0-simulator sim-arm64
build_lib iphonesimulator sim-arm64 arm64-apple-ios14.0-simulator

xcodebuild -create-xcframework \
  -library "$out/libishcore_device.a" \
  -library "$out/libishcore_sim-arm64.a" \
  -output "$out/IshCore.xcframework"

echo "Built $out/IshCore.xcframework"
