# A whole Linux under proot

A bundled binary is one binary. What a coding agent actually wants is a package
manager, and on Android that is the thing W^X takes away: since API 29 SELinux
denies an app `exec` on anything under its own data directory, so nothing
downloaded can ever be run. Termux stayed at `targetSdk` 28 for years over
exactly this, and lowering ours is not on the table — the three foreground
services are written against the typed model and `POST_NOTIFICATIONS`, all of
which is 33-and-later behaviour.

**proot gets past it by not exec'ing anything.** On intercepting `execve` it
substitutes its own loader for the program, and that loader maps the guest
binary and its ELF interpreter itself. Mapping is the permission W^X leaves
granted; exec is the one it takes away. The single file that really is exec'd is
the loader, and `get_loader_path()` reads `PROOT_LOADER` before anything else —
so shipping proot and its loader as `lib*.so` in the native library directory,
which is where "Bundled tools" in `../AGENTS.md` already puts executables, is
the whole of the fix. Nothing is patched to make that true.

**One patch, and it is ours: `--read-only`.** `-0` fakes root by handing the
owner read and write on every path the guest touches, for the length of the
syscall (`fake_id0`'s `HOST_PATH` hook), and the owner may `chmod` its own files
whatever their mode. Between them the read-only directories (see "Read-only
directories" in `packages/entoli_core/lib/model/AGENTS.md`) were writable in the
guest as if nothing had
locked them. `tool/android/patches/proot-read-only.patch`, applied by
`build.sh`, adds `--read-only PATH`: the hook skips anything under PATH, so the
kernel's refusal reaches the guest, and a small extension refuses `chmod`,
`fchmod` and `fchmodat` there with `EROFS`. The driver passes it for each of
`Shell.start`'s `readOnly` — the chat's `resources/` and the skills and agents
directories, one list the backend builds for every shell — binding at its own
host path whatever it has not bound at a clean one already. Checked on a host
build of the same tree: without the flag a guest root overwrote, deleted,
renamed and `chmod`ed a `0444` file in a `0555` directory; with it, each was
refused and reads still worked.

**The distribution is Alpine, and one version of it.** The core's
`model/rootfs.dart` is the catalog, const data like the voice models. Alpine is
4 MB against Debian's 120, it is an official tarball rather than somebody's
build of one, it is `.tar.gz` where the alternatives are `.tar.xz` — which a
phone's `tar` cannot pipe and Dart decodes at a crawl — and `apk` is a package
manager from the first command. What it is not is glibc, so a prebuilt binary
someone downloads may refuse to run; a second entry here is what would answer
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

**The project workspace is bound into the guest at `/root`, not the data
directory at its own Android path.** The model sees `~` for the project
workspace and `~/chats/<id>` for the chat's own, not the full `/data/user/0/...`
path. The rest of the device is not there. Skills are bound at
`/opt/skills-bundled` and `/opt/skills` so their scripts are reachable, with a
project's own two skills dirs beside them at `/opt/skills-bundled-project` and
`/opt/skills-project` — and only where each directory exists on disk, proot
refusing a binding to a path that is not there (`ProotTerminal.driverFor` drops
one at resolution, which is asked per command). The file tools translate `~`
and guest paths back to the host's, since they use the host filesystem.
`ShellDriver.commandFor` builds the proot invocation per chat, because the bind
mounts and `-w` need the chat's own `cwd` and `home`. The `-w` flag takes the
guest path of the chat workspace (e.g. `/root/chats/<id>`), not `.` — proot
stores `-w` as the guest cwd, and `.` resolves against the guest root, not the
host's working directory.

**proot creates mode-0000 stubs at its bind targets, and they are why
`tree_ops.dart` exists.** Where a bind's guest path does not exist in the rootfs
— the four `/opt/skills*` paths and `/etc/resolv.conf` are what this app's binds
produce, since the Alpine tarball has none of them — proot creates an
inaccessible placeholder to mount over. In the guest the stub is invisible; on
the host it is poison, because `dart:io` cannot list a mode-0000 directory, so a
recursive delete over a rootfs that hosted a session dies on one and a `cp` that
has to read one does too — both were live on a device. The selected rootfs is
shared across projects, so setup does not copy it. Terminal rootfs deletion
still goes through `removeTree`, which `chmod -R u+rwX`es first because a guest
`chmod` is a real one on the host and may have closed directories that have to
be reopened to be deleted.

**`HOME` inside the guest is the project's workspace, not `/root`.** The rootfs
is one directory shared by every project and outside what a backup carries, so a
`~/.gitconfig`, an `npm` cache or a key written there belongs to whichever chat
wrote it last and is gone on a reinstall. The project workspace is the
project's, is backed up, and is the directory the chat's own working directory
sits in — so `cd ~` from a turn reaches the workspace the model is already told
to leave work in, and one project is one environment. What it costs is that
dotfiles and tool caches are among the project's files: the workspace explorer
lists them and a backup carries them.

Per project rather than per chat because that is what an environment is for — a
clone or an installed package is worth having in the next conversation, and a
per-chat `HOME` would fetch it again every time.

It is `LocalShell` that sets it, from the `home` its caller passes beside `cwd`:
the driver says whose home a command's is and cannot know which project is
running. Only where it says so — a guest, or Android, where the machine's own
home is a shared app user's — a desktop's `HOME` is the user's own and the tools
there expect what is in it.

**The guest driver's environment is the whole of its base.** Every path the host
toolset names is the host's, and a `TMPDIR` under the app's own directory is not
where a guest's `/tmp` is. That used to be a rule a sandbox kept — replacing the
toolset rather than layering over it — and is now the shape: a driver carries
its own environment, and there is no host one beside it to replace. Settings
still win over it, which is the rule that was already there.

**Which one commands run in is read per command**, through the same seam
`LocalShell` re-reads `environment` through, so installing a Linux or going back
to Android reaches the next command rather than the next launch. That is why
`driverFor` is synchronous and `RootfsStore` has a `directoryOfSync`: it is
asked before every command, and on this side of the app that is one `stat`.

**Android keeps no `/etc/resolv.conf`**, and a guest program reads nothing else
to find a resolver. So `BundledTools` writes one — from what
`ConnectivityManager` says the current network uses, which is the user's own DNS
rather than a public resolver picked here on their behalf, and the only reason
the app asks for `ACCESS_NETWORK_STATE`. It is written at every launch and bound
over the guest's copy, so it is one file whatever is installed and it follows
the network the device is actually on rather than the one it was on the day the
rootfs was downloaded. Android saying nothing writes nothing: a guest that
cannot resolve a name is honest, where a silent fallback to someone else's
resolver is not.

The invocation itself is `proot.dart`: `prootDriver`, a pure function so that
the whole of what this feature does can be pinned by a test on a machine with no
Android on it. What it answers is the guest's `ShellDriver`, and the machine's
own shell is the host driver, the other one: `LocalShell` runs whichever it is
handed, and to it a guest is only a longer command that ends in a shell.
`--kill-on-exit` because a killed tracer otherwise leaves its tracees running;
`--link2symlink` because a package manager unpacks with hard links and app
storage may not have them; `-0` because `apk` wants to be root, which is a lie
told to the guest rather than a privilege — the process is still the app's own
uid to the kernel.

What it costs is worth knowing: proot is ptrace-based, so filesystem-heavy work
is noticeably slower than native, which is why the guest driver's description
tells the model so. What it does not cost is size — 300 KB an ABI, against git's
12 MB, and the rootfs is downloaded rather than shipped.

Building it is `build.sh` again, beside llama.cpp's server. proot is termux's
fork rather than proot-me's, for the Android work already in it, and its one
dependency is talloc, which is built **from `talloc.c` alone** against
`talloc-config.h` — the
answers talloc's own build system would have worked out by running test
programs, which it cannot do when cross-compiling. That is why there is no waf
step here and why the result is one object file. Two adjustments to proot, and
only two: an `#include <string.h>` upstream leaves out, which clang now refuses
rather than warns about, and `PROOT_UNBUNDLE_LOADER`, which keeps the loader a
file of its own instead of one extracted to app storage and exec'd — the thing
that cannot work here.
