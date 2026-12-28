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

**The chat's shell state** — see `shell-state.md` beside this file: the
`.entoli-shell/` directory and what a command's trap writes there, the move
note the model reads, the fingerprint, a sandboxed run's directory and exports,
and a sub-agent's one-shot. Read it when changing what a command keeps or drops.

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

**How long a command may run** — see `command-timeouts.md` beside this file:
`commandTimeout` and `maxCommandTimeout`, what a timed-out command keeps and
the wording that points it at a background job. Read it when changing `bash`'s
timeout.

**What the sandbox takes** — see `sandbox.md` beside this file: Linux's 6.12 and
Landlock ABI 6, unprivileged user namespaces and `hide_brokers`; Windows's MXC
ProcessContainer, `wxc-exec.exe` and the probe. Read it when changing
`landlock.dart` or `windows_sandbox.dart`.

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
