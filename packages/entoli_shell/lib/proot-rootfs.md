# The Alpine rootfs

See "A whole Linux under proot" in `proot.md`. Read it when changing the rootfs
catalog or its install.

**The distribution is Alpine, and one version of it.** The core's
`model/rootfs.dart` is the catalog, const data like the voice models. Alpine is
4 MB against Debian's 120, it is an official tarball rather than somebody's
build of one, it is `.tar.gz` where the alternatives are `.tar.xz` — which a
phone's `tar` cannot pipe and Dart decodes at a crawl — and `apk` is a package
manager from the first command. What it is not is glibc, so a prebuilt binary
someone downloads may refuse to run; another entry here is what would answer
that.

**The tarball's checksum is pinned and checked before anything is unpacked.**
Everything in there becomes a program this device will execute, so arriving is
not the same as being what was checked — the bargain `tool/android/versions.sh`
already makes for what is built into the APK. Bumping Alpine is a line in the
catalog.

**The system's `tar` unpacks it, not `package:archive`.** A rootfs is symlinks,
execute bits and the odd hard link — `/bin/ls` is a link to busybox, and a
busybox with no execute bit is a Linux that cannot run its first command — and
Dart can write none of the three, having no `chmod` at all. `tar -xzf` gets all
three right and is faster besides. It is injected into `FileRootfsStore` so a
test can watch what it was asked to do, and the real one is tried on `PATH`
before `/system/bin/tar`, the two-step `LocalShell` already takes to find a
shell.

Where it lives is `<cacheDir>/rootfs/`, outside the data directory, for the
reason the voice models are: the app's `backup.dart` zips that directory whole,
and a restore _replaces_ it. A `.complete` marker written last is the whole of
what "installed" means.
