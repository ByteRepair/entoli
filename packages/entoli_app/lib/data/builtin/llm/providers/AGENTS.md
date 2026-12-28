# The CLI program classes

The detail behind "A program in the model's place" in
`packages/entoli_app/lib/data/builtin/llm/AGENTS.md` — the class each program
is, the copy of it Entoli keeps and signs in, the folders one entry keeps, and
how each program's session is driven. Read it when changing a provider class,
an install, a sign-in or a session.

## The copy, and its sign-in

**Entoli keeps its own copy of each program, and signs it in.** `ownCopy` is
`<cache>/<workFolder>/bin/<command>`, the cache being where a copy that goes
missing is fetched again rather than lost. `install` asks the subclass's
`latestRelease` for the build its guest runs (`CliGuest.abi`, a
`HostCliGuest`'s own unless a test names one): Claude CLI's is the program
itself from `downloads.claude.ai/claude-code-releases` — `latest` for the
version, that version's `manifest.json` for each platform's SHA-256 and size,
the musl build where the guest is musl (`CliGuest.musl`) — taken as it is rather
than run as an installer, since `claude install` would only add a launcher on
the user's `PATH`; Codex CLI's is two assets GitHub's releases API names for the
target (musl on Linux, a zip on Windows, a tarball elsewhere) — `codex` and
`codex-code-mode-host`, its `companions`, the program code mode runs the model's
scripts in and which Codex looks for beside itself. Without it every `exec` a
code-mode model such as `gpt-6-luna` makes fails inside Codex, and with it every
one of Entoli's tools called from such a script, before anything reaches the
loop. Each asset's `digest` is its hash, and a release stating none is refused;
a copy missing a companion is not `installed`, so it is fetched again. Each file
is checked against its hash, taken out of its packing (`CliPacking`:
`BareProgram`, `TarGzProgram`, `ZipProgram`, read in Dart so no platform needs a
`tar`), given its execute bit, and renamed into place, the CLI's own last, so a
copy in use is replaced whole. `locate` prefers it over the default name on
`PATH`, which is what makes the copy the tour signed in the one every session
runs. Signing in is the program's own: `statusArguments` exit 0 when signed in
(`claude auth status`, `codex login status`), and `CliSignIn` runs
`signInArguments` (`claude auth login --claudeai`, `codex login`), takes the
first `https` link it prints — error output read a whole line at a time, so a
link split between two writes is not taken at its first half — and ends signed
in when the program exits 0 and its status agrees. `signOutArguments` (`claude
auth logout`, `codex logout`) are what Sign in again runs first.

## One account per entry

**Each provider is its own account, apart from the user's.** Under
`<cache>/<workFolder>/`, `bin/` is the program, shared; `data/<provider-id>/`
is what the program keeps — its sign-in, settings, history and caches — in
place of the user's `~/.claude` or `~/.codex`; `work/<provider-id>/` is the
empty folder that provider's sessions run in, kept apart from `data/` so the
two never mix. `homeEnvironment` is what tells the program: `CLAUDE_CONFIG_DIR`,
which moves `.claude.json` with it and on macOS names the Keychain entry
`Claude Code-credentials-` and the first eight hex of the folder's SHA-256, so
each folder is its own Keychain sign-in; and `CODEX_HOME`, which holds
`auth.json`. An entry's own `env` wins over it. So two entries on one program
are two accounts, and signing in through Entoli never signs the user's own
`claude` or `codex` in or out. The folders are named by the entry's id, which
is why a CLI entry has its id before it can sign in — a new one is given its id
as its page opens, and its folders are taken back when it is left unsaved
(`forgetCliEntry`, in `providers_editor.dart`) — and the settings notifier's
`setProviders` `forget`s them when the entry is removed, beside its stored key.
In the cache rather than the data directory, deliberately: the data directory is
backed up and synced, and a sign-in is a secret. A cleared cache costs a
sign-in, not a leaked token. `withConfig` reads one program for another entry
with the same ports, which is how the UI gets an entry's program from
`cliProgramsProvider`.

## Claude CLI

`ClaudeCliProvider`'s session is one `claude -p` in stream-json on both
sides, run in one empty folder every session of the entry shares —
`<cache>/claude-cli/work/<provider-id>/`, the cache `main` hands
`CliProvider` — so no project's `CLAUDE.md` is picked up and what the CLI
keeps per working directory (its cache's MCP logs, its project entry in
`.claude.json`) is kept once rather than once per session; the files a session
is handed sit in `claude-cli/sessions/<id>/`, which goes with it. It runs with
`--tools ""` (Claude's own tools off), `--permission-mode dontAsk` over an allow
list of Entoli's server alone — `--tools ""` leaves `EndConversation` while MCP
tools are present, and this refuses it and anything else that slips through
rather than asking — `--strict-mcp-config`, `--no-session-persistence`, the
system prompt by `--system-prompt-file` (argv has a length limit and the prompt
can pass it) and `--effort` from the loop's word. Its
`--include-partial-messages` lines are Anthropic's raw stream events, so
`AnthropicEventReader` — lifted out of `AnthropicClient` for this — reads them
into the same chunks.

## Codex CLI

**Codex CLI is a server rather than a pipe of messages.**
`CodexCliProvider`'s session is one `codex app-server`, Codex's JSON-RPC
over stdio, holding one ephemeral thread run in
`<cache>/codex-cli/work/<provider-id>/`: Entoli's system prompt is the thread's
`baseInstructions`, each new user message a `turn/start`, and the reply streams
back as item notifications. Entoli's tools are the thread's dynamic tools, so no
MCP bridge is needed: Codex calls one with an `item/tool/call` request carrying
the call's id, and waits for the response. A reply ends where calls arrive.
Those read with the same output are one reply (the hand-out waits one event-loop
turn, `Timer.run`, not a duration), and one that arrives after its reply went
out is the next reply. That is the one rule that also covers code mode, where a
model such as `gpt-6-luna` runs a script in Codex's own `exec` tool and calls
tools from inside it, so the model's response never names them. Code mode is
the model's own (`tool_mode` in Codex's catalog), not a switch: with its host
disabled, those models' `exec` calls fail. In code mode Codex lists every tool
other than `exec` and `wait` inside `exec`'s description, and only Codex's base
instructions, which Entoli's system prompt replaces, teach the model to call
them from there; without them it calls nothing and answers in text.
`features.code_mode.direct_only_tool_namespaces=["functions"]` (the namespace
of every tool that has none) offers them as the model's own again,
`apply_patch` included (see below).

What is switched off is by `-c` (`argumentsFor`): Codex's feature
flags by `features.<name>=false`, since `--disable` refuses a name a later
release has dropped where config only warns; web search; the
request-user-input tool; the bundled skills; and `notify`, which the ChatGPT
app points at a program of its own. The thread has no environments and a
read-only sandbox, which leaves `apply_patch` offered but unable to write.
MCP servers in the user's `config.toml` (the ChatGPT app adds a
`node_repl`) are switched off one by one by name (`userMcpServers`):
overriding the table with an empty one keeps every server. Any request
other than a tool call — an approval, a question — is answered with an
error, there being nobody to ask. The program a default name falls back to
is the ChatGPT app's copy. The models offered are what a ChatGPT account
was offered when this was written, and depend on the plan; the user adds
any other as the provider's own.

## Copilot CLI and Antigravity CLI

**Copilot CLI and Antigravity CLI are driven over ACP.** Neither GitHub nor
Google lets a third party call the plan's models by API, so both programs
are run the way an editor runs them, as an Agent Client Protocol agent on
stdio (`copilot --acp --stdio`, `agy acp`). `AcpProvider` (`acp.dart`)
is what they share, `AcpSession` the session: `initialize` with no file
system or terminal of Entoli's, `session/new` in the provider's work folder
with Entoli's tools as an HTTP MCP server (the same `McpToolBridge` Claude CLI
reaches, its headers as ACP's list of name and value), the system text as the
session's `systemPrompt` where the agent takes one (override where it offers
that, else append) and in front of the first prompt where it does not, then
the model by the `model` config option or the older `session/set_model`, a
model it does not offer failing the session with the list it does. Each new
user turn is a `session/prompt`; text and thought chunks stream as they come,
`usage_update`'s `used` is the reply's input. A reply ends where the agent
calls Entoli's tools through the bridge: calls read together are one reply
(`Timer.run`, as Codex's), the bridge holds each, and the next step's results
answer them; the prompt's response ends the last reply, by its `stopReason`.
A call's id is `acp_<tag>_<n>`, the tag random per session, since the loop
keys sub-agents and jobs by it and a chat outlives its sessions. The bridge
and stdout are two channels, so text the agent wrote before a call can be read
after the reply carrying it went out: it is held and opens the next reply,
and only output with no prompt turn open strays the session. Every request but
`session/prompt` is waited on for a minute, so an agent that never answers
`initialize` cannot hold a sign-in check open. A permission the agent asks for
is for a tool of its own and is refused (`reject_once`); any other request is
answered with an error.

Neither has a status command, so `signedIn` opens a session and an
`auth_required` (-32000) is signed out, and said as "sign it in again"
wherever it comes back; `signOut` is ACP's `logout` where the agent advertises
it, and otherwise the provider's folders forgotten, then checked: a sign-in
kept in the system's credential store survives that, and is said rather than
left for Sign in again to find still signed in.
Copilot's own tools are held off by its flags — `--deny-tool` for shell,
write, url and memory, `--disable-builtin-mcps`, `--no-custom-instructions` —
and Entoli's server let through by `--allow-tool=entoli`; its home is
`COPILOT_HOME`, the model also `COPILOT_MODEL`, the effort `--effort`. The
machine's `COPILOT_*`, `GH_TOKEN` and `GITHUB_TOKEN` are not inherited, since
a token there signs it in as whoever that is. It
signs in by `copilot login --web-flow`, whose page calls back to a loopback
port. Its release is GitHub's: one tarball (a zip on Windows) holding the one
program, its SHA-256 the asset's `digest`. Antigravity names no variable for
its home, so `HOME` (and `USERPROFILE`) is moved to the provider's data folder,
and its permissions are by file: `prepare` writes `toolPermission` and an
allow of `mcp(entoli/*)` into `.gemini/antigravity-cli/settings.json` there,
keeping what else the file says, through a rename and one write at a time,
since sub-agents start sessions beside a turn's. It signs in by `agy acp --login`. Its release
is the manifest its own installer reads, per platform, naming the archive and
its SHA-512 (`CliChecksum.sha512`); the tarball holds `antigravity` beside
other files, taken out by name (`TarGzProgram(member:)`). The models each
lists are what the plans offered when this was written; only Gemini 4 Neon's
window is published (512k), so the rest are taken as 200k, and Copilot's as
the 128k it serves. Nothing here has run against either program: the shapes
are the ACP spec's and the programs' docs'.

## What a test hands a session

Where it runs and the bridge are ports a session is handed:
`ClaudeCliProvider.over` takes a `CliGuest` (a test's is a `HostCliGuest`
over a fake `LaunchCli`; the real one launches `launchProcess`, a
`CliProcess` over `dart:io`'s) and a `BindToolBridge`
(`McpToolBridge.bind`). What the bridge decides is `McpToolRoutes`, a
JSON-RPC request in and its answer out, and `McpToolBridge` is that behind
a socket — the token check and the HTTP translation, which no test covers,
since no test binds a port. The session's tests run over a fake process
and a bridge with no socket under it, playing the CLI by printing its
stream events and calling the routes. `CodexCliProvider.over` takes the
guest alone, and its tests play the app-server over the same fake
process, line by line.
