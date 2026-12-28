# The iSH emulator

Why iOS runs a Linux emulator in-process, the fork and its FFI driver,
bring-up status, interrupts and the rootfs. See `AGENTS.md` for the iOS
overview.

## Why no host shell

iOS refuses an app a child process. `fork`, `exec` and `posix_spawn` are denied
by the sandbox, and no entitlement — App Store, AltStore or Developer Mode —
changes that short of a jailbreak. So the shell every other platform has, the
one that does `Process.start` of `/bin/sh` or a bundled `proot`, cannot work
here at all. An iOS build with no answer to that is one where every command the
agent runs fails, which is the whole of why this platform ships an emulator
instead.

The emulator is iSH, a git submodule under `tool/ios/ish/src/` (shallow —
`shallow = true` in `.gitmodules`, so `git submodule update --init` fetches
one commit, not the full history) and built as a static library linked into
the app (see "The iSH driver" below). The submodule is our fork,
`ByteRepair/ish`, on its `linuxkit` branch:
[ios-linuxkit](https://github.com/rcarmo/ios-linuxkit), which is iSH with an
AArch64 guest, as one snapshot commit, and what Entoli changes in it a commit
each on top, rather than patch files applied here. A snapshot because upstream's
history carries workflow files, which a push needs the token's `workflow` scope
for; the commit names the upstream revision and the pull requests it holds.
**`linuxkit` is never force-pushed**: every commit an Entoli commit has pinned
must stay reachable, or an old checkout's shallow fetch of it can fail, which is
also why the branches pinned before it stay. It runs a Linux
userspace **in-process**: no child process, and no writable-executable memory
either, which is the other iOS ban. iSH's threaded-code interpreter is a table
of function pointers with tail-calls rather than a JIT that emits machine code,
which is exactly what lets it run on a stock, non-jailbroken device. ios-linuxkit's native
JIT and its ahead-of-time translations are left out of the build: the first
wants executable memory, and neither has been shown stable on a device.

**The interpreter takes faults on purpose**: a gadget that reaches a stale TLB
entry or a copy-on-write page faults on the host, and a `SIGSEGV`/`SIGBUS`
handler (`ish_app_native_fault_install`, in `ish_boot`) replays it as the
guest's. Without it the first such fault takes the app.

## The iSH driver

`IshShell` is the iOS `Shell`, the way `LocalShell` is the desktop-and-Android
one. It is a session of its own rather than `LocalShell`'s per-command runs:
booting the guest per command would cost too much, so iOS keeps one persistent
shell per chat, a single guest process whose stdin is fed base64 lines and whose
stdout is read for a marker, driven through `dart:ffi` on a long-lived
background isolate so a guest command does not block the UI.

The dispatcher script that session runs — the trap that turns a Ctrl-C into a
130 while the shell survives, the `EXIT` trap that reports where `exit` left
it, the base64 line that keeps a multi-line command from stealing the queue —
lives in `packages/entoli_core/lib/model/shell.dart` (`dispatcherScript`). iSH
runs it inside the guest's own `/bin/sh`, which is what makes a `cd` or an
`export` in one command stick for the next, the contract the agent is told on
every other platform too (`LocalShell` keeps it in `.entoli-shell/`).

iSH's `current` is thread-local and the workers call in from whatever Dart
pool thread they land on, so the bridge does its own guest work (the binds,
the `cwd` open) as init and hands the thread back to init once a child is
started: left on the child, `current` names a dead task after that shell
exits, and the next session's bind faults on its freed `fs`. That was a
device crash on the second command after a setup's launch checks.

A CLI provider's program (`ish_pipe_init`) gets its stdio as host pipes typed
`S_IFIFO` in the guest: an ad-hoc fd's stat is otherwise zero, and Node takes
a stdin of no type as already ended, so Claude Code exited 0 unread. What is
written to it is queued, not written: `ish_pipe_write` copies the bytes onto a
queue a thread of the session's writes whole and in order, since a new
session's first line is the whole conversation since the last compaction, and
one blocking `write(2)` held the main isolate until the guest had read it all.
The thread shares the queue and outlives the session while a write is still
blocked on a program that holds the pipe without reading.

## Bring-up status

The app launches and runs on an iOS simulator, with the emulator linked: the
startup chain (data directory, secrets, the bundled skills' self-heal) runs
end to end, the UI renders, and the FFI entry points resolve at runtime —
`ishLinked` true, `ishBridge` and `ishFakefsifyFn` non-null,
evaluated in the running app over the VM service.

1. **Install a rootfs and run a command — done, on the simulator.** The
   rootfs half ran end to end (fetch, SHA-256 check, in-process unpack,
   `.complete` marker), and the first command through the guest has since
   run: a `!uname -a` bypass turn and a full agent turn through the `bash`
   tool both came back rc 0 with iSH's own uname string, cwd
   `/root/chats/<id>` — `ish_boot`/`ish_session_init`/`ish_session_run`
   exercised end to end, on record in the chat's `conv.jsonl`. What the
   simulator cannot answer is the device half of it, which is the next item.
2. **The link wiring is xcconfig, not CocoaPods.** `ios/Flutter/Ish.xcconfig`,
   which Debug and Release both include, force-loads the right
   `IshCore.xcframework` slice per SDK and name the system libraries
   (`-lz -lbz2 -lxml2 -lsqlite3 -liconv`) a podspec would have carried; there is
   no Podfile. The framework itself is built by `tool/ios/ish/build.sh` (LLVM's
   clang and lld wanted for the vdso; `brew install llvm lld`, both keg-only and
   not on PATH by default). `tools/fakefsify.c` is deliberately not compiled —
   its `main()` collides with the app's; `tools/fakefs.c`'s `fakefs_import` is
   what `ish_fakefsify` wraps. The app build never runs `build.sh`, so a local
   `dist/` is whatever was built last: after `ish_bridge.c` changes, run it
   again, or the app links a bridge without the new entry points and the
   lookup throws (CI's cache is keyed on the bridge, so a release rebuilds).
   Each looked-up name is kept by hand — `Ish.xcconfig`'s `ISH_KEEP_NAMES`
   against the dead-strip, on for arm64 alone since the x86_64 simulator slice
   links no iSH, and `Release.xcconfig`'s `STRIP_STYLE` against the archive's
   strip, both saying why — and `test/data/local/ish_test.dart`
   fails when the list and `ish_ffi.dart`'s lookups disagree; `nm -gU` on
   the archived `Runner` is how to see that every name is there.
3. **The runtime path on a real device.** The IshShell/FFI/dispatcher chain
   has only answered on the simulator so far; a device run is the step left
   before a store build.

## The interrupt, and its escalation

See `ish-interrupt.md` — the stop on the calling isolate, live output, the
hangup behind a second and the worker each run owns. Read it when changing
cancellation, timeouts or the guest worker.

## The rootfs

The Alpine a device downloads is the **aarch64** minirootfs Android's arm64
devices run, as `alpineEmulated`: a catalog entry of its own whose one image is
under `EmulatedLinux.key`. Its id is its own too, so that an x86 Alpine a build
on an earlier emulator installed (`alpine`, `alpine64`) is never run as this
one; `EmulatedTerminal` answers that such a pick is no Linux at all, and the
next launch's setup installs this one in its place (`AlpineSetup.repeats`) as
`deleteLeftovers` deletes that one. `EmulatedLinux` is the `LinuxHost` that says so: what iOS is
offered and which image it fetches, where Android's is `ProotLinux` over its
ABI. It is unpacked into
iSH's fakefs, the SQLite-backed filesystem iSH models in-process, and the
unpacking cannot use the system `tar` (the same exec ban): `FileRootfsStore`'s
`tar` callback is iSH's own `fakefsify` tool, linked in, which converts a
libarchive tarball into the fakefs layout without spawning anything.
