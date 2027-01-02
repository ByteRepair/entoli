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

## The sessions that take Entoli's tools over the bridge

Copilot CLI and Antigravity CLI share `BridgeCliSession`
(`bridge_session.dart`), on `CliProcessSession`: programs whose own tool loop
is off, whose every tool call arrives as a `HeldToolCall` from `ToolBridge`,
and whose reply ends at `LlmStop.toolUse` carrying those calls. What is shared
is the call ids (`<program>_<tag>_<n>`), the reply a held call becomes, what
the program says while the loop is busy with tools, and how a turn ends.

## Copilot CLI

`CopilotCliProvider`'s session is `copilot --headless --no-auto-update --stdio
--no-auto-login`: Copilot's headless server, JSON-RPC 2.0 over stdio framed by
a `Content-Length` header, which is what the SDKs driving Copilot speak
(`copilot_rpc.dart`). A body ends with no newline, so the session reads bytes
(`framed`) and `MessageFrames` cuts them at each header's length rather than
at line ends. `connect` shakes hands on protocol 4 and one
`session.create` holds the conversation: `systemMessage: {mode: "replace"}`
puts Entoli's prompt in Copilot's place, `tools.excludedTools: ["builtin:*"]`
takes its own tools away, `permissions: {mode: "allow-all"}` lets Entoli's be
called without a prompt (the loop has its own approvals),
`enableConfigDiscovery: false` keeps the folder's and the user's settings out,
and `mcp.servers.entoli` is the bridge. Each turn sends `session.send` with the
prompt, the reply streams as `session.event` notifications
(`assistant.message_delta`, `assistant.reasoning_delta`, `assistant.usage`),
and `session.idle` ends the turn — `aborted` being one that did not finish.
`session.error` carries the runtime's own words, and `no_account` is said as
the sign-in to refresh. `signedIn` runs a server for the question and asks
`auth.getStatus`, there being no exit code that says it.

## Antigravity CLI

`AntigravityCliProvider`'s session is headless `agy --input-format stream-json
--output-format stream-json --agent entoli --disable-slash-commands`, run in a
folder of the session's own under `antigravity-cli/sessions/<id>/`.
Antigravity has no flag for a system prompt or a tool set: its custom agent is
a Markdown file, `.agents/agents/entoli.md`, whose front matter says
`excludeDefaultComponents: true` (Antigravity's own prompt and tools gone, only
the body sent as the system prompt), `tools: []`, `inheritMcp: false` and
`mcpServers` with Entoli's bridge and each of its tools `eager: true`. Three
Antigravity tools stay whatever the agent says — `manage_task`,
`list_resources`, `read_resource` — no setting of its removing them. Each turn
is `{"event":"user","message":{"content":…}}` on stdin, the reply streams as
`step_update` `agent_response` deltas, and `result` ends the turn with its
`usage` (and the whole `response` where nothing streamed): `SUCCESS`,
`CANCELED`/`INTERRUPTED` unfinished, anything else the turn's failure. Sign-in
is `agy login`, status `agy login --status` (exit 0 signed in), and its home
stays the entry's own so the account does. The agent's input is text, so
nothing is read as an image.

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
