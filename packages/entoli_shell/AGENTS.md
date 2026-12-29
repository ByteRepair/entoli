# The shell package

`entoli_shell` is where commands run: this machine's shell under Landlock,
Seatbelt or MXC, the downloaded Linux under proot, the iSH emulator on iOS, the tools
the APK ships, and the read-only modes and tree deletes they need. It implements
the core's `Shell`, `SandboxHelper`, `SandboxFolders` and `RootfsStore`, and
the CLI providers' `CliGuest`, the place their program runs. What a command
runs under — `ShellDriver`, `Toolset` and `Proot`, in `lib/shell_driver.dart` — is
its own, since nothing in the core asks for one.
`lib/entoli_shell.dart` is the one entry point. Where commands run is a
`TerminalEnvironment` (`lib/terminal_environment.dart`): `HostTerminal` on a
desktop, `ProotTerminal` on Android, `EmulatedTerminal` on iOS. Each says
whether it runs on this device, how its commands are confined, and opens into a
`Terminal`: the `LinuxHost` Settings describes, the shell turns run in, and the
CLI providers' guest. `EntoliApp.terminals` lists the ones an app carries, and
`AppSession.start` opens the first that runs here. The rest (`openRootfsStore`,
`installBundledTools` and so on) are functions of what the app holds, bound in
`packages/entoli_app/lib/core/platform/host.dart`.

The iSH XCFramework and the Android binaries are the app's native build (`ios/`,
`android/`, `tool/`); the Dart here finds them by name
(`DynamicLibrary.process()`, the `agent_chat/tools` channel).

## Bundled tools

What `/system/bin/sh` gets you is toybox: `ls`, `cat`, `grep`, `sed`, `find`,
`tar` and about a hundred and fifty more — and no `git`, which for a coding
agent is most of what is missing.

The app used to ship one, cross-compiled against bionic beside a curl and an
OpenSSL that existed only to give it https. It no longer does. **git comes from
the rootfs now**: `apk add git` inside Alpine is one command, and a
distribution's own package is patched for a CVE by someone whose job that is,
where the three built here were ours to notice and rebuild and then ship as an
update every user had to install. What that costs is honest and worth stating —
on a device with no rootfs installed there is no git at all, and the agent is
back to toybox. See "A whole Linux under proot" in `lib/proot.md`.

So what rides inside the APK is proot and llama.cpp's server, and `BundledTools`
lays them out at startup; nothing else about the shell changes, since the
workspace, the `cwd` and `LocalShell` are all where they already were.

**They live in the native library directory because it is the only place an app
may execute a file from.** Since Android 10, SELinux denies an app targeting API
29 or higher `exec` on anything under its own data directory — the W^X rule that
kept Termux pinned at `targetSdk` 28 and off Play. The library directory is not
that, so a binary there runs. Two details follow from it and both are
load-bearing: the files must be named `lib*.so`, since that is all the installer
extracts out of an APK, and `useLegacyPackaging` has to be on or they are mapped
from inside the APK and there is no file to run at all. That last one is
APK-wide — AGP has no per-library lever — so every other native library, the
Flutter engine included, is stored compressed and unpacked at install time as
well. The APK shrinks and the installed app grows by what was previously read
straight out of it.

`<cacheDir>/tools` is a tree of **symlinks** into that directory rather than
copies. A copy would be another twelve megabytes, and — being in app storage —
one nothing may execute; the link is followed at exec time, so what the kernel
sees is the file where it is allowed to be. They are repointed on every install
rather than kept, because the library path carries an install-specific segment
and every link from before an update points at nothing.

The cache directory rather than the data one, for the reason the voice models
are there: the app's `backup.dart` zips the data directory whole, and a backup
carrying a tree of links into an install that no longer exists is worse than
useless. On Android that is the support directory and so is not evictable — see
"Where the models live" in `packages/entoli_voice/lib/AGENTS.md`.

The environment is the rest of it, and with git gone it is `TMPDIR` and little
else. It rides in the host `ShellDriver` — the value that says what a command
runs under, and the one `LocalShell` layers its defaults and the settings over —
so the one place that decides what a command runs under decides this too, and
settings still win over all of it: a variable the user set is the one that
reaches the command.

**What was laid out and what the model is told about it are one value**, the
`Toolset` `install` answers with. `names` is what the system prompt says is
there, and it is null now that nothing is laid out by name — a build that
bundles a command again sets it, and the prompt follows without a second place
to remember. The rule reads the other way too, which is the harder half: taking
a tool away has to reach the prompt in the same breath, or the model finds out
one `command not found` at a time. That is why `platformDescription` on Android
says when no Linux is installed and where one comes from, and, with a Linux,
names its package manager as what installs anything else.

**The toolset is frozen at build time**, and what is bundled is the whole of
what can be run directly: nothing downloaded may be executed, so there is no
package manager here and cannot be one. What lifts that is not another binary
but proot, and a whole Linux behind it — see "A whole Linux under proot" in
`lib/proot.md`, which is where a package manager actually comes from.

Building them is `tool/android/`: `versions.sh` pins what is built and its
checksums, `build.sh` cross-compiles talloc and then proot against it, and
llama.cpp's server for arm64, `stage.sh` puts the result where the APK packages
it from. The output needs nothing but `libz`, `libdl` and `libc`, all of which
Android already ships, and `build.sh` checks that against the NDK's sysroot
rather than leaving the phone to say so. None of it is checked in: CI builds it
through `.github/actions/bundled-tools`, cached on the recipe and the versions,
and the release build refuses an APK that came out without proot in it.

Nothing being checked in is also why a locally built APK is the one that ships
without them: a `dist/` from an older run stages what it has and no more, and
`jniLibs/` is ignored, so the gap shows up on a phone rather than in a diff.
Missing proot then reads as the Terminal page having lost its catalog, which is
drawn from the same answer. **So the page says which it is**: an ABI that
Android answered with and no proot beside it is a build fault, and it names the
two commands that fix it rather than describing a device that cannot run a
Linux. Only whoever built the APK can reach that, since the release build
refuses one with no proot in it.

Everything here is also **ours to update**: nothing on the device does it for
us, so a CVE in a bundled tool is a version bump in `versions.sh` and a release
every user has to install. That is the cost that took git out of this list, and
it is worth weighing before anything is added back to it.

## Where the rest is

- `lib/AGENTS.md` — Running the commands (the local shell), and pointers to the
  other notes.
- `lib/proot.md` — A whole Linux under proot: the guest, its rootfs and the
  proot build.
