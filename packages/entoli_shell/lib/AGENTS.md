# The shells

`entoli_shell` is where commands run: this machine's shell under Landlock,
Seatbelt or MXC, the downloaded Linux under proot, the iSH emulator on iOS, the tools
the APK ships, and the read-only modes and tree deletes they need. It implements
the core's `Shell`, `SandboxHelper`, `SandboxFolders` and `RootfsStore`, and
the CLI providers' `CliGuest`, the place their program runs. What a command
runs under — `ShellDriver`, `Toolset` and `Proot`, in `shell_driver.dart` — is
its own, since nothing in the core asks for one.
`entoli_shell.dart` is the one entry point. Where commands run is a
`TerminalEnvironment` (`terminal_environment.dart`): `HostTerminal` on a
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

## Running the commands

The shell's contract, `bash`, background jobs and the user's `!` are the core's:
see `packages/entoli_core/lib/agent/tools/AGENTS.md` and
`packages/entoli_core/lib/agent/loop.md`.

`Shell.canRunCommands` is what a machine with no shell changes, and it is not
one failing command — it is the whole loop. With no shell there is nothing to
run, so `bashTool` is dropped from the request and a system prompt with no tool
instructions is used; the turn ends when the model replies with text and no tool
call, the same termination signal the shell path uses.

**What the commands run under is a `ShellDriver`, and which one is resolved
rather than named.** The host driver is the machine's own shell — `bash` then
`sh` off `PATH`, then `/bin/bash`, `/system/bin/sh`, `/bin/sh`, the two places a
shell sits that a `PATH` may not name, a stripped environment and Android, which
has no `/bin` at all. It was `/bin/bash` or `/bin/sh`, which meant a phone was
offered the `bash` tool and then failed every command it ran, one at a time.
Nothing found is a null driver and `canRunCommands: false`, which is the honest
answer: the loop stops offering a tool there is nothing behind. The other driver
is the guest — see "A whole Linux under proot" below. A desktop's
`HostTerminal` runs the first and Android's `ProotTerminal` the second, each
resolving its driver per command. **Android gets the guest or nothing.** Its
own shell was offered as "Host" until the Linux became what everything leans on
— package installs, the startup tools, the CLI programs — and a turn run on
toybox with no `/bin` only failed further in. With no Linux picked,
`ProotTerminal.driverFor` is null there, as iOS's shell is with none installed,
`LocalShell.withoutDriver` tells the model why, and the first-run setup is what
installs one. `LocalShell` runs whichever it is handed, since to it both are a
command that ends in a shell, and that is the whole of what a new driver owes
it.

On Windows the host driver wants `bash.exe` or `sh.exe` off `PATH`, skipping
anything under `%SystemRoot%` — WSL's `System32\bash.exe` runs a Linux that
cannot take a Windows path — then Git for Windows' bash, found under
`%ProgramFiles%\Git` or beside the `git.exe` on `PATH`. There is no `setsid` and
no signal there: a stop or a timeout is `taskkill /T /F`, the one way to take
bash's children with it, and the interrupt step is skipped. The AppImage
runtime's `APPIMAGE`, `APPDIR`, `ARGV0` and `OWD` are stripped from every
command's environment; they describe the app, not the machine.

**Every command is told where the workspaces are.** `ENTOLI_PROJECT_WORKSPACE`
and `ENTOLI_CHAT_WORKSPACE`, in every project, set last so no setting can point
them elsewhere (`workspaceEnvironment`, which both `LocalShell` and `IshShell`
compose). Inside a guest they are the guest's words for the two — the guest
root and the chat's path under it — and the host paths everywhere else. `HOME`
answers the same question only inside a guest; on a desktop it is the user's
own, and a script wanting the project workspace — a skill's, keeping state
there — had nothing to go on but a path the model copied out of its prompt.
The file tools keep their own words, `project:` and `chat:`: a prefixed path
cannot climb out. A model copies paths between the two all the same, so
`resolveWorkspacePath` reads a leading `$ENTOLI_…` as its prefix, sanitised
alike, and the result carries a note naming the prefix in
`ToolResult.notes`, beside a background job's, so a reload tells the model
the same.

**The shell creates the directory it is told to stand in if it is not there.** A
spawn `workingDirectory` that does not exist fails with an ENOENT that names
neither the directory nor the reason, and the cwds the app hands the shell are
its own laid-out paths that may legitimately be missing: a project workspace
before its first chat — the startup tools' install runs in one — or one a user
deleted from the Files app. So `_spawnInGroup` makes it before `Process.start`,
in the one place every run spawns through.

**Each command is a shell of its own, and the chat's state is what its trap
wrote down.** A fresh subshell per command with nothing kept made a `cd` or an
`export` a private joke: the model moved the shell in one command, and the next
was back in the workspace having heard nothing. The chat still keeps that
state, but in a directory of its workspace now — `.entoli-shell/cwd` and
`.entoli-shell/env` (`export -p` text) — because a command is a process that
ends: one run's output goes to a job's log and its call may be left running,
so the shell cannot be a process every later command queues behind. The script
sources what is there and `cd`s to it; an `EXIT` trap writes both back, and an
`INT` trap writes them and exits 130. A guest's standing directory is a guest
path, kept and restored the same way. `restart` drops both; a change in what
the shell runs under (its driver's command or the composed environment) drops
what was exported, as a respawn used to. A sandboxed run follows and reports
the directory but keeps its exports its own, and a sub-agent's one-shot keeps
neither. `Shell.standingIn` and the composer's bar read the same directory.

**A stop is a Ctrl-C first.** `kill()` sends `SIGINT` to the process group and
`SIGKILL` after a grace, so the `INT` trap runs: the interrupted shell exits
130 with its output so far, the directory it had moved to stands, and a stop the
command ignores is killed. A timeout is the same interrupt, worded as one, and
it takes the group with it once the shell has answered — a background child
that ignored the interrupt would otherwise keep running. The group is the
shell's own where `setsid` is there to make one; a host without it (macOS)
gets one from bash's job control instead — `_jobControlScript` runs the
command as a bash of its own in a fresh group and writes the group's id to
`.entoli-shell/<token>.group` for the kill to signal, so what the command
spawned goes with a stop there too. This is what the dispatcher's traps do on
iOS (`IshShell`), which still runs the chat's commands in one persistent
emulated shell per chat: booting the guest per command is not an option there.
The dispatcher script, its sentinel and the base64 line (`dispatcherScript`,
`dispatcherMarker` in `model/shell.dart`) are the iSH shell's; `LocalShell` has
no session any more.

**The command's label is the model's own word for it.** `bash` takes an optional
`description`, five to ten words on what the command does, and the reply draws
it as the row's label in place of "Used tool: bash" — Claude Code's design: no
second model reads the command to name it, so the label costs nothing. It is the
agent's claim about its command and nothing checks it. It is shown beside the
command, never in its place: the approval banner draws it above the command
(`approvalPurpose`), so the user sees the intent and what will run, and the
classifier reads it labelled as the agent's claim, judging the command and
asking where the two disagree. A call without one, and the user's `!`, keep the
tool's name.

**How long a command may run is Claude Code's two minutes and ten.**
`BuiltinOptions.commandTimeout` is what a call naming no `timeout` gets, two
minutes, and `maxCommandTimeout` is the most one may name, ten — Claude Code's
120,000 and 600,000 milliseconds, measured. It was three minutes for both, and
the chat that prompted the change had 25 commands hit it, mostly builds and CI
waits. The user's `!` gets the ten: they typed it and are there to stop it.

A command killed at its timeout keeps what it printed — the interrupt hands
back the output so far — and `ShellResult.timedOut` says that is why it
stopped. Here Claude Code and this
part ways on purpose: Claude Code moves a timed-out command to the background
and lets it run, reporting
`Command did not complete within its 120s timeout and was moved to the background (ID: …)`.
A command here could be left running too, now that it is a job of its own, but a
timed-out command is still killed and `bash` adds to its result, where
background jobs are offered, that something that long goes in again with
`background: true` — the model's own bound is what it chose, and a command that
ran past it has already cost the turn the wait. The descriptions say it ahead:
`command`'s that the whole output comes back and is saved past the limit, so
`| tail` buys nothing and a pipeline killed at the timeout loses all `tail` was
holding — 14 of that chat's 21 empty timeouts were pipes into `tail` or `head` —
and `timeout`'s and `background`'s that anything that may outlast the timeout is
a job.

A command that moved the shell records the directory it left it in, on the
result as a fact, and the projection words the change into a note the model
reads — the note is derived at wording time from the fact the part carries, not
baked into the output, so a reload words what the live turn did and the output
stays what the command printed. It tracks the directory across the turn's
commands and notes a move once it has been told where the shell is standing; the
turn's opening move is un-noted, the model having run the `cd` itself. The
composer's bar watches the same directory live while a `!` command is being
typed, and a tap copies it out.

What a shell is spawned with — its command and environment — is fingerprinted
in `.entoli-shell/fingerprint`, and a change drops what commands exported, as a
respawn used to: a variable added in settings, or a Linux installed or deleted,
reaches the next command rather than the next launch — the first one after the
app starts too, since the fingerprint is on disk.

**What the sandbox takes on Linux** is 6.12, whose Landlock (ABI 6) scopes
signals, and unprivileged user namespaces: Landlock's network rules name ports
and not addresses, so localhost alone is a network namespace of the command's
own (`landlock.dart`). Older kernels are not supported, and Ubuntu 24.04 and
later refuse the namespaces unless
`kernel.apparmor_restrict_unprivileged_userns` is 0. There the command is not
run, and says why. Path sockets are outside Landlock's reach, so the helper
hides the ones something listens on that would run a command for whoever asks
(`hide_brokers`). CI lifts the restriction, so the helper's tests run there
and fail, rather than skip, where it does not work.

**What the sandbox takes on Windows** is MXC's ProcessContainer, whose host
support comes with Windows 11 24H2 and 25H2's 2026 PSEC updates. `wxc-exec.exe`
is Microsoft's executor rebuilt without its telemetry routing by
`ByteRepair/windows-sandbox`; the app's build fetches that repo's latest
release (`tool/windows/fetch-sandbox.ps1` in the root repo) and ships it beside
`entoli.exe`. `WindowsSandboxHelper` writes one MXC request JSON per command —
writes only the grant, reads over the user's profile folders, localhost alone
unless `network`, the environment layered over the profile block MXC builds —
and prefixes the shell argv with `wxc-exec.exe <policy> --`. The policy sits in
the system temp, carries the command's environment, and is removed when the run
ends (`ReleasingSandboxHelper`). Windows has no
`setsid` and no Ctrl-C: a stop or timeout is `taskkill /T /F` on `wxc-exec.exe`,
whose job (`KILL_ON_JOB_CLOSE`) ends the tree. A host the probe (`wxc-exec
--probe`) answers no to stays `Confinement.none`, and the Terminal page keeps
saying sandboxing is unavailable.

**A sandboxed command still moves the chat.** A confined run (see "Approvals"
in `packages/entoli_core/lib/agent/approvals.md`) follows and reports the chat's
directory, and keeps its exports its own — which is what the tool description
says. It starts where the chat stands (`Shell.standingIn`, read from `.entoli-shell/cwd`)
and its trap writes where it finished to its token's file, which the shell takes
as the chat's standing directory when the run ends. A guest's `pwd` is a guest
path, and is kept and restored the same way.

Sub-agents run `oneShot` instead: a fresh subshell per command, no state, no
sharing. A fan-out of workers wants concurrency rather than a terminal, and a
shell they all `cd` around is as many races as there are of them. The flag
reaches the shell and the prompt and the tool description together, so the model
is not told a state it cannot keep.

**The output a running command is printing is visible while it prints.** A
`ShellRun` carries an output listener beside its result, and the agent watches
it where a callback is handed to it, reporting each change at `watchInterval`'s
pace — a hundred milliseconds, the last value inside an interval being the one
sent, since what the block shows is the tail as it is now. What it reports is a
tail of the output, newlines kept. A run also hands its chunks to a listener
keeping a copy (`ChunkedRun.chunks`) — a blocking job's log, so moving it to the
background leaves the whole of what it printed there. The final result is the
whole output, and the block on screen is gone the moment the pair completes,
the conversation keeping only the pair. Nothing here is persisted and a
sub-agent's commands are not watched, the callback being null where the agent is
one.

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
back to toybox. See "A whole Linux under proot".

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
"Where the models live".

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
one `command not found` at a time. That is why `platformDescription` says on
Android that there is no git and where one comes from.

**The toolset is frozen at build time**, and what is bundled is the whole of
what can be run directly: nothing downloaded may be executed, so there is no
package manager here and cannot be one. What lifts that is not another binary
but proot, and a whole Linux behind it — see "A whole Linux under proot" below,
which is where a package manager actually comes from.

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

## A whole Linux under proot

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
which is where "Bundled tools" above already puts executables, is the whole of
the fix. Nothing is patched to make that true.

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

Building it is `build.sh` again, beside git. proot is termux's fork rather than
proot-me's, for the Android work already in it, and its one dependency is
talloc, which is built **from `talloc.c` alone** against `talloc-config.h` — the
answers talloc's own build system would have worked out by running test
programs, which it cannot do when cross-compiling. That is why there is no waf
step here and why the result is one object file. Two adjustments to proot, and
only two: an `#include <string.h>` upstream leaves out, which clang now refuses
rather than warns about, and `PROOT_UNBUNDLE_LOADER`, which keeps the loader a
file of its own instead of one extracted to app storage and exec'd — the thing
that cannot work here.
