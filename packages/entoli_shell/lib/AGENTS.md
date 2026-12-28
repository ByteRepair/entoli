# Running the commands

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
is the guest — see "A whole Linux under proot" in `proot.md`. A desktop's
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
it where a callback is handed to it, reporting each change at `shellWatchInterval`'s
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

See `packages/entoli_shell/AGENTS.md` — Bundled tools: the APK's native
library directory and why they live there, the `<cacheDir>/tools` symlinks,
`Toolset` and what the model is told, the build in `tool/android/` and what
an update costs. Read it when changing what the APK ships or how it is laid out.

## A whole Linux under proot

See `proot.md` — A whole Linux under proot: the `--read-only` patch, the Alpine
catalog and its checked tarball, `tar` unpacking, the guest's `/root`, skills
binds, `HOME`, the mode-0000 stubs and `tree_ops`, `resolv.conf`, the
`prootDriver` invocation and the proot build. Read it when changing the guest
or its rootfs.
