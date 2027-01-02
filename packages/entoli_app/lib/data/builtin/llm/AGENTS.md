# The CLI providers

## A program in the model's place

The clients, `LlmProvider` and the registry are the core's: see
`packages/entoli_core/lib/agent/llm/AGENTS.md`.

`CliProvider` (`providers/cli.dart`) is the third kind beside the two wire
formats: another harness's command-line program — Claude CLI, Codex CLI,
Copilot CLI and Antigravity CLI — answering Entoli's turns under the user's
own sign-in. Its config is the program's `LlmApi` with a `command` (a path,
or a bare name looked up on `PATH`, null for the subclass's `defaultCommand`)
and an `env` laid over the app's own environment; `baseUrl` is empty and no key
is asked for (`KeyFree`). `providerOf` reads it by API before anything else, so
a CLI entry is never mistaken for the endpoint its catalog id names. The program
is found on the login shell's `PATH` (the `HostCliGuest`'s `loginPath`, set by
`main` from the same capture the shell uses), since a desktop launch inherits
one that misses `~/.local/bin`. A default name found nowhere on it falls back to
a copy another app ships (`bundledCopies`): on macOS, Claude Desktop keeps its
own `claude` under `~/Library/Application
Support/Claude/claude-code/<version>/<build>/`, replaced on each update, so the
newest is looked up per session rather than stored — run outside a Desktop
session it signs in as any `claude` does. A phone runs the programs in its Linux
(below); only an Android build with no proot has nowhere to run one, and there a
CLI entry offers no models and the dialog offers the API only where `supported`
says it can run. What of the app's own environment reaches the program is the
subclass's (`inherits`): an Entoli started from inside a Claude Code session — a
Claude Code terminal, a Claude Desktop session — carries that session's
variables, `CLAUDECODE` among them, and `ClaudeCliProvider` hands on none of its
`CLAUDE*`, `ANTHROPIC_*` or `MCP_*` ones then, since they would make its
`claude` a child of that session: its id, its account email, its proxy for the
API.

No program's models are in models.dev, so what the app knows of one —
its context window above all — is the subclass's `knownModels`: each a
`ModelInfo` with its `context` (200k for Claude's aliases, 272k for Codex's),
the user's own `customModels` first. A provider answers for one model
through `LlmProvider.modelInfo`, which is `modelInfoOf` unless a class knows
of models no catalog lists, and `CliProvider` falls back to `knownModels`
there. The backend asks an endpoint it holds rather than `modelInfoOf`
directly — `contextWindowOf`, which the context page and auto-compaction
read, and `_resolveModel`'s image and PDF gate — so a chat on any of them
reports the window it has rather than the Total Context guess. The pickers,
which hold a config and no endpoint, still ask `modelInfoOf`, which only costs
them a display name.

**Where a program runs is its `CliGuest`, and nothing else.** A guest
says the ABI its programs are built for, whether they are musl, what they
start with, how packages go in, and how a process is started; every start —
a session, a status check, a sign-in, a package install — goes through
`CliProvider.run` to it. The guests are `entoli_shell`'s
(`packages/entoli_shell/lib/cli_guest.dart`, `proot.dart`, `ish_pipe.dart`).
`main` sets `CliProvider.platformGuest` once, from the device's terminal
environment (`Terminal.cliGuest`, in `terminal_environment.dart`): a
`HostCliGuest` on a desktop, whose programs are this machine's processes
with its environment as the subclass's `inherits` passes it on; a
`ProotCliGuest` on Android; an `IshCliGuest` on iOS; none on an Android
build with no proot, which is the one place `supported` is false. A
provider given a guest of its own (`ClaudeCliProvider.over`) runs there
instead, which is how a test runs one over a fake.

**A program can be started on a terminal.** `start(…, terminal: true)` runs it
on one where the guest has one to give (`hasTerminal`), each guest its own
way through `spawn(…, terminal:)`. iOS's is the bridge's: one of iSH's own
pseudo-terminals, made the way iSH's app makes its Terminal's
(`pty_open_fake`), as the program's stdio and controlling terminal, whose
screen is the session's stdout pipe and whose keyboard is a thread of the
bridge's typing the stdin pipe into it, the way `tty-real.c`'s thread types
the real one. Line discipline, echo, termios and the window size are iSH's
tty layer, nothing in the guest stands between, and the caller only ever
writes a host pipe. Android's is util-linux's `script` under proot
(`LinuxCliGuest.underScript`), installed from Alpine's `util-linux-misc` the
first time it is asked for, a real kernel's pseudo-terminal being what proot
has; the system's own `script` on macOS and on a Linux that has it; none on
Windows, which keeps pipes. It is given a
wide size, so a program does not wrap a long link across lines. The process
comes back a `TerminalCliProcess`: what it prints arrives without the
terminal's escapes or line-ending carriage returns, and a line written to it
ends in a carriage return, which is Enter to a program reading keys. The
sign-in runs this way, since Claude CLI reads a pasted code only as keys
from a terminal and takes nothing written to a pipe.

**A Linux of the app's own has no browser, so its programs are given the
app's.** On a terminal there (`LinuxCliGuest.withBrowser`), `BROWSER` names
`/usr/local/bin/entoli-open`, written in the guest where it is missing, which
prints `entoli-open` and the address to the terminal. The sign-in takes a page
named that way over the first link the program prints, in whichever order they
come: Claude CLI asks its browser for the page whose callback reaches its own
`localhost` listener, which finishes the sign-in with no code, and prints the
page that shows a code only as a fallback.

The two phones' guests are `LinuxCliGuest`s: Alpine's `PATH`, `HOME` and
`LANG` and the subclass's `guestEnvironment` stand in for the app's
environment, which is Android's or iOS's; their programs are the musl
builds; and packages go in with `apk`. The rootfs is the one the Terminal
settings picked, looked up at each start, so the one the first-run setup
installs is used without a restart, and with none the start says to
install one.

`ProotCliGuest` starts the program under proot as a process of the phone:
`prootProgram` (`packages/entoli_shell/lib/proot.dart`) is the terminal driver's proot
running one program rather than a shell, with the program's cache folder
bound at its own host path, so its file, its `data/<id>/`, its `work/<id>/`
and a Claude session's files are one path inside the guest and out and
nothing is translated. Its builds are the arm64 ones (`linux-arm64-musl`,
`aarch64-unknown-linux-musl`). Claude CLI's docs ask for `libgcc`,
`libstdc++` and the system's `ripgrep` on a musl Linux, so its
`guestPackages` are `apk add`ed in the guest before the program is put in
place, and a failure there is a failed install. The sign-in's callback is
the program's own `localhost` server, which proot shares with the phone, so
the phone's browser reaches it. What is not known is how either behaves
under proot on a real device — Codex's own exec sandbox above all; nothing
here has run on one.

`IshCliGuest` starts it inside the emulator (`GuestCliProcess`, the iSH
bridge's pipe session): its builds are the arm64 ones, as proot's are. The
emulator sees the app's data directory at its own path,
which is why iOS keeps the programs' cache there
(`EmulatedTerminal.cliCacheRoot`) rather than in the OS cache, and why nothing
needs binding.

**The split is interface against lifecycle.** `CliProvider` owns what every
such program shares: finding it, its environment, and `CliClient` — the
`LlmClient` that pools `CliSession`s. The loop resends the whole
conversation each step; the client finds the parked session whose `seen`
conversation the new one extends (by `CliClient.markOf`: role and ids,
text where there are no ids, since the loop keeps its own reasoning), with
the same `CliSessionSpec` — model, leading system text, tools, effort,
which a program is told once on its command line — and feeds it only the
rest. No such session means a fresh one, told the past as a transcript
(`transcriptOf`), since a program takes a new message and not a history it
did not live through. A session is parked the moment its completion is
read, so a consumer that stops on the reply does not take it down; one
stopped part-way is closed. Parked sessions go after ten minutes or past
four, and `close` takes every one down. What a session *is* belongs to the
subclass, through `start`. Every program's session is a
`CliProcessSession`: one process speaking JSON a line at a time (or in
frames, where a session says `framed`), whose
lifecycle — the exchange in progress, held calls against new input, the
end, the exit and the close — is written once there; a subclass says what
a line means and how input and results are written.

The class each program is, the copy of it Entoli keeps and signs in, the
folders one entry keeps, and how each program's session is driven:
`packages/entoli_app/lib/data/builtin/llm/providers/AGENTS.md` — read it when
changing a provider class, an install, a sign-in or a session.

How Entoli's tools reach a program over MCP, and the call that waits on the
loop: `packages/entoli_app/lib/data/builtin/llm/mcp-bridge.md` — read it when
changing the tool bridge.
