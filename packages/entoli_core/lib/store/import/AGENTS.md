# Importing from other agent tools

One `ImportSource` child per tool (`claude_import_source.dart`,
`codex_import_source.dart`, `t3code_import_source.dart`,
`antigravity_import_source.dart`). A child only reads: its `read()` fills an
`ImportData` with what it found and, per kind, the lines about what it could
not read. The base class (`model/import/import_source.dart`) scans that data
and imports one kind at a time — chats, instructions, skills, agents, MCP
servers — through `ImportRun`, which writes and counts it through
`ImportContext`'s `ConversationImporter`/`PromptImporter`/`ImportTargets`.
`ImportFiles` reads the files, `ImportRoots` says which folders may be read,
`ReadOnlySqlite` opens a database on a copy, `mcp_config.dart` reads an
`mcpServers` map without its values and `MiniToml` reads Codex's TOML. The
base class checks the source's `ImportChoice` for each kind; the app's
`ImportController`
calls each kind per source and catches what fails, so a kind that fails is
named under the tool in the report ("Failed to import: Chats") and the rest
still run. The UI holds a `List<ImportSource>` and draws/drives each one from
`tool`, so nothing outside a source names a tool's format.

**The rules every source keeps.** Read through `ImportContext.fs` only, and
only under the tool's own root (`ImportRoots`) and folders a tool recorded;
never the home directory, temp, Downloads, Entoli's data or cache directory,
or a path outside those. Never write in the tool's directory: SQLite is
copied to `tempDir` and opened there (`ReadOnlySqlite`) — on our own copy,
read-write with `query_only` on, since SQLite refuses a WAL database read-only
with no `-shm` beside it, which is what every closed Codex and T3Code
database is. Each distinct failure is one line, not one per query. Every
parse is tolerant — a bad line is skipped and counted, an unknown type
ignored, a missing field not an error — and a failure is an issue line against
the kind it belongs to, not a throw. Only words, instruction files, skills,
agents and MCP server definitions are taken; settings, permissions, env
**values**, models, reasoning, tool calls and results are left alone. The
ledger (`imports.json`) is keyed by the tool's own session/thread id, so a
second run skips what it took. A project folder (`ImportRoots.projectFolder`)
must lie outside every tool's own directory (`~/.claude`, `~/.codex`, `~/.t3`,
`~/.gemini`, `CODEX_HOME`, Claude Desktop's application-support stores): a
session recorded there ran in a tool's store or its scratch — T3Code keeps its
worktrees under `~/.t3/scratch`, a Claude Desktop session with "No folder" runs
in a scratch workspace — so its conversation imports with no project rather
than claiming one.

## Claude Code (`~/.claude`)

- Sessions: `projects/<encoded-cwd>/<session-id>.jsonl`; one record per line
  with `type` `user`/`assistant`/`summary`/`custom-title`/`system`/
  `file-history-snapshot`, `uuid`/`parentUuid` forming a tree, `isSidechain`
  for sub-agent sessions and `isMeta` for injected records.
  `message.content` is a string or blocks of `text`/`thinking`/`tool_use`/
  `tool_result`. The main thread is the chain from the newest record back
  through `parentUuid`; sidechains and other branches are dropped, as are
  thinking and tool blocks. The harness's `<system-reminder>…</system-reminder>`
  blocks inside a user message are dropped with them. `cwd` names the project
  folder; a `custom-title` record gives the title (its `customTitle`), then a
  `summary` record, then the first user line. Claude's own cleanup deletes
  sessions after 30 days by default, so old ones may simply be gone.
- Instructions: `~/.claude/CLAUDE.md` (global); per project `CLAUDE.md`,
  `.claude/CLAUDE.md`, `CLAUDE.local.md`, `.claude/rules/*.md`.
- Skills: `~/.claude/skills/<name>/SKILL.md`, project `.claude/skills/`;
  legacy `.claude/commands/*.md` become single-file skills.
- Agents: `~/.claude/agents/*.md`, project `.claude/agents/`.
- MCP: `~/.claude.json` (`mcpServers`, `projects[*].mcpServers`) and project
  `.mcp.json`; only variable/header names are kept.
- Not read: settings, permissions, hooks, env values, the model. Claude
  Desktop's local-agent roots (`~/Library/Application Support/Claude*`) are not
  read.

## Codex (`~/.codex`, or `CODEX_HOME`)

- Sessions: `sessions/YYYY/MM/DD/rollout-*.jsonl` and `.jsonl.zst` (zstd,
  decompressed by `archive`'s `ZstdDecoder`), and `archived_sessions/`.
  `session_meta` carries `payload.id` and `payload.cwd`; `response_item`
  messages with role `user`/`assistant` carry `input_text`/`output_text`
  blocks, and the `<environment_context>` block Codex puts at the top of a
  session is dropped. Developer messages, `reasoning` (opaque encrypted
  content), tool records, `event_msg` and `turn_context` are skipped.
- `state_5.sqlite`'s `threads` (id, rollout_path, cwd, title,
  first_user_message) is read through `ReadOnlySqlite` for a title and cwd a
  rollout lacks; a database without a `threads` table, and a thread with no
  session file, are issue lines, not conversations.
- Instructions: `~/.codex/AGENTS.md` and project `AGENTS.md`.
- Skills: `~/.agents/skills/<name>/SKILL.md` and project `.agents/skills/`
  (legacy `~/.codex/skills/`, and `~/.codex/prompts/*.md` as single-file
  skills).
- Agents: `~/.codex/agents/*.toml` and project `.codex/agents/*.toml`, read by
  `MiniToml` (`name`, `description`, `developer_instructions`).
- MCP: `~/.codex/config.toml` `[mcp_servers.*]` and project
  `.codex/config.toml`; `http_headers`, `env` and `env_vars` give names only.
  A remote server's `bearer_token_env_var` becomes the `Authorization` header
  name (the user enters the value); a local server's are its variable names.
  Other config (model, approval, sandbox, features) is not read.
- Not read: memories (`memories_*.sqlite`, `goals_*.sqlite`), the Desktop app's
  Electron data, `history.jsonl` and `session_index.jsonl`.

## T3Code (`~/.t3/userdata`)

- `settings.json`: `mcpServers` (names and variable names only).
- `state.sqlite` (V1: `projection_threads`, `projection_thread_messages`) and
  `statev2.sqlite` (V2: `orchestration_v2_projection_threads`,
  `orchestration_v2_projection_messages`, `orchestration_v2_legacy_imports`
  and `orchestration_v2_projection_provider_threads`), read through
  `ReadOnlySqlite`. V1's message table has a `text` column; V2's holds the
  text in `payload_json` (`$.text`). A thread's workspace is its project's
  `workspace_root` in `projection_projects`. A database without its threads or
  messages table, or whose messages table has no thread or text column, is an
  issue line.
- A thread is skipped when the ledger already holds the Claude or Codex
  session it came from: the provider thread's `payload_json.nativeThreadRef.
  nativeId` is that session's own id, so a Codex rollout T3Code ran is
  imported once by whichever source runs first (Codex is listed before
  T3Code). T3Code's own `provider_session_id` handle is not that id and is
  never taken for one; `orchestration_v2_legacy_imports` names only the thread,
  and an older schema's session column, where it has one, is the other origin.
- Not read: attachments, branches, tool activity, and settings beyond MCP.

## Antigravity (`~/.gemini/antigravity`, and the CLI's `~/.gemini/antigravity-cli`)

- Both roots are read where they exist: the app keeps its store in
  `~/.gemini/antigravity`, the CLI in `~/.gemini/antigravity-cli`.
- Conversations: `brain/<uuid>/.system_generated/logs/transcript_full.jsonl`
  (fallback `transcript.jsonl`), steps with `source` `USER_EXPLICIT` and
  `MODEL`; thinking, `tool_calls` and tool-result steps are dropped. A user
  step keeps only what is inside its `<USER_REQUEST>…</USER_REQUEST>` wrapper —
  the `<ADDITIONAL_METADATA>` and `<USER_SETTINGS_CHANGE>` blocks beside it
  are the CLI's. `created_at` is the step's time. `conversation_summaries.db`'s
  `conversation_summaries` gives the title and the `workspace_uris` (`file://`
  URIs; one with a host names no path here and is skipped) by
  `conversation_id`; `history.jsonl` and `annotations/<uuid>.pbtxt` are the
  fallbacks. A `brain/<id>` folder in the app's store that has nothing to read
  does not shadow the CLI's copy of the same id.
- MCP: `~/.gemini/config/mcp_config.json` and workspace
  `.agents/mcp_config.json`; an empty config file is not an error.
- Not read: Entoli's own isolated CLI account under
  `~/Library/Caches/entoli/antigravity-cli/`; the `.pb`/`.db` conversation
  files beside the transcripts and `state.vscdb` in this version.
