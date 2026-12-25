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
base class checks the selection for each kind; the app's `ImportController`
calls each kind per source and catches what fails, so a kind that fails is
named under the tool in the report ("Failed to import: Chats") and the rest
still run. The UI holds a `List<ImportSource>` and draws/drives each one from
`tool`, so nothing outside a source names a tool's format.

**The rules every source keeps.** Read through `ImportContext.fs` only, and
only under the tool's own root (`ImportRoots`) and folders a tool recorded;
never the home directory, temp, Downloads, Entoli's data or cache directory,
or a path outside those. Never write in the tool's directory: SQLite is
copied to `tempDir` and opened read-only there (`ReadOnlySqlite`). Every parse
is tolerant — a bad line is skipped and counted, an unknown type ignored, a
missing field not an error — and a failure is an issue line against the kind
it belongs to, not a throw. Only words, instruction files, skills, agents and
MCP server definitions are taken; settings, permissions, env **values**,
models, reasoning, tool calls and results are left alone. The ledger
(`imports.json`) is keyed by the tool's own session/thread id, so a second run
skips what it took.

## Claude Code (`~/.claude`)

- Sessions: `projects/<encoded-cwd>/<session-id>.jsonl`; one record per line
  with `type` `user`/`assistant`/`summary`/`system`/`file-history-snapshot`,
  `uuid`/`parentUuid` forming a tree, `isSidechain` for sub-agent sessions and
  `isMeta` for injected records. `message.content` is a string or blocks of
  `text`/`thinking`/`tool_use`/`tool_result`. The main thread is the chain from
  the newest record back through `parentUuid`; sidechains and other branches
  are dropped, as are thinking and tool blocks. `cwd` names the project
  folder; a `summary` record gives the title. Claude's own cleanup deletes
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
  blocks. Developer messages, `reasoning` (opaque encrypted content), tool
  records, `event_msg` and `turn_context` are skipped.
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
  `.codex/config.toml`; `http_headers` and `env` give names only, and
  `bearer_token_env_var` the name of a variable. Other config (model, approval,
  sandbox, features) is not read.
- Not read: memories (`memories_*.sqlite`, `goals_*.sqlite`), the Desktop app's
  Electron data, `history.jsonl` and `session_index.jsonl`.

## T3Code (`~/.t3/userdata`)

- `settings.json`: `mcpServers` (names and variable names only).
- `state.sqlite` (V1: `projection_threads`, `projection_thread_messages`) and
  `statev2.sqlite` (V2: `orchestration_v2_projection_threads`, its message
  table, and `orchestration_v2_legacy_imports`), read through
  `ReadOnlySqlite`. A database without its threads or messages table, or
  whose messages table has no thread or text column, is an issue line. A
  thread imported from a Claude or Codex session is skipped when the ledger
  already has that session, and so is one V2 marks as a legacy import of one;
  T3Code is listed last for the same reason.
- Not read: attachments, branches, tool activity, and settings beyond MCP.

## Antigravity (`~/.gemini/antigravity-cli`)

- Conversations: `brain/<uuid>/.system_generated/logs/transcript_full.jsonl`
  (fallback `transcript.jsonl`), steps with `source` `USER_EXPLICIT` (the
  `<USER_REQUEST>…</USER_REQUEST>` wrapper stripped) and `MODEL`; thinking,
  `tool_calls` and tool-result steps are dropped. `history.jsonl` gives a
  title/workspace by `conversationId`.
- MCP: `~/.gemini/config/mcp_config.json` and workspace
  `.agents/mcp_config.json`.
- Not read: Entoli's own isolated CLI account under
  `~/Library/Caches/entoli/antigravity-cli/`; the IDE/app's `.pb` or `.db`
  conversations and `state.vscdb` in this version.
