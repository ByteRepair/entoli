# On-disk layout

See `AGENTS.md` for the section index. Migrations and projects have their own
notes beside this one.

## On-disk layout

`<dataDir>/projects/<project>/` holds `chats/`, `workspace/` and `memory/` (the
project's memories), and `project.json` — the project's own overrides: the
temporary-chat TTL, the command environment, whether it keeps an auto-memory
store, and its work folders (`writableDirs`; see "Work folders" in
`packages/entoli_app/lib/ui/settings/AGENTS.md`).

A chat is `chats/<chat-id>/` with `state.json`, `conv.jsonl`, `meta.json`,
`sm.json` (its dynamic cards), `inbox.json` (unheard background reports,
created on first use), `resources/`, `draft/` and `subagents/`. Its commands run
in `workspace/chats/<chat-id>/`, inside the workspace the project shares.
`state.json` also keeps the composer's unsent draft while the page is left,
its files under `draft/`; a draft stays on the device it was typed on and is
not synced.

`<project>/skills/<name>/` is a skill and `<project>/agents/*.md` a project's
agents; per-project precedence and conformance are in `skills-and-agents.md`.
An Omada-on project puts My Team between them: `default` < `my-team` <
project, agents only (My Team ships no skills). Bundled skills and agents live
in the binary (`model/bundled_skill_data.dart`), written at build time by
`tool/gen_bundled_skills.dart` from `assets/prompts/projects/<project>/` (the
locally written skills and agents) and tagged per project, so the library the
model reads cannot be poisoned from the skills directory and a project sees
only what it is meant to.

**The presets are the local skills; the fork's skills are the marketplace's.**
Skills once bundled from `ByteRepair/skills` releases moved out: the
marketplace repo carries the skills tree as a submodule pinned at a release
tag and imports entries into `data/skills/` there (see the marketplace repo's
notes). What a release ships is the fork's; the marketplace imports it, the app
bundles none of it, the Skills tab serves those entries internally, and the
user installs what they want. A locally written skill's licence files in its own directory,
registered per skill for the licence page (see "What the app is" in
`packages/entoli_app/lib/ui/settings/AGENTS.md`). A non-text file (a font, an
archive) is embedded base64 beside its text siblings
(`BundledPromptFile.binary`), read back as bytes by the self-heal and export.

`<project>/skills-bundled/` is a read-only on-disk copy of the project's
bundled skills, only so `bash` can reach a skill's scripts (which want a real
base directory); it is self-healed
from the embedded data at startup (a drifted file re-written by checksum, a
stray deleted). It sits beside `skills/` so deleting one's own skill cannot
reach the presets.

`settings.json` is this device's app settings document: every app-scope key
`keys.dart` declares, among them the model defaults and `llmProviders` (whose
entries carry no key: provider API keys and the TURN password live in the
secret store beside the sync identity, `AppSecrets`, out of a backup zip —
see "Backing it all up" in `packages/entoli_app/lib/ui/settings/AGENTS.md`).
The user's global `AGENTS.md` — the instructions for every turn in every user
project — sits beside it. `<dataDir>/reminders.json` is the triggers' one JSON
list (see "Triggers" in `triggers.md`); the boot receiver reads it with no engine running,
hence the rename on write. `<dataDir>/instruction_files.json` holds the linked
instruction files (see "Workspace instructions" in
`packages/entoli_core/lib/agent/memory/AGENTS.md`); being this machine's paths, it is
out of backups and sync. `<dataDir>/sync/<deviceId>/` is the replica kept of a
paired device's settings (see "Data dir layout" in
`packages/entoli_app/lib/data/sync/storage.md`). `<dataDir>/sync/offline/<device>/`
is a paired device's kept chats, laid out as `projects/` with a `copies/`
ledger (see "A chat kept offline" in
`packages/entoli_app/lib/data/sync/mirroring.md`). `<dataDir>/integrations.json`
is switched-on integrations and what was filled in for those that sign in,
passwords in the secret store; out of backups and sync (see
`packages/entoli_core/lib/agent/integrations/AGENTS.md`).
`<dataDir>/mcp_versions.json` is the protocol version some MCP servers speak,
for the next connection; machine-local (see
`packages/entoli_core/lib/agent/mcp/AGENTS.md`). `<dataDir>/imports.json` is
what this machine has imported from other agent tools, keyed by tool and the
tool's own session id, so a later run skips it; machine-local (see
`packages/entoli_core/lib/store/import/AGENTS.md`). `<dataDir>/bot_avatars.json`
is imported Bot Avatar definitions, one JSON list, offered beside the presets
in the avatar editor (see
`packages/entoli_core/lib/model/bot_avatar/AGENTS.md`). `<dataDir>/models.json`
is models.dev trimmed to what the app reads, refetched daily (see "The model
catalog" in `packages/entoli_app/lib/ui/widgets/AGENTS.md`).
`<dataDir>/state.json` holds what has no chat to live under yet: the new-chat
screen's draft in the same `draft` keys a chat's `state.json` uses, its files
under `<dataDir>/new_chat_draft/`; other keys there are kept when the draft
changes. Data dir and cache locations:
`packages/entoli_paths/lib/AGENTS.md`. `WorkspaceProvider`
also reads the workspace half in Kotlin, for Android's Files app with no
engine running (see "The workspaces in the Files app").

The filesystem is a `FileSystem` from `package:file`, held by `AppConfig` as
`fs`: the disk where the app runs, memory in the share viewer. In widgets it
is `fileSystemProvider`; the workspace explorer's reads and writes are
`Workspace` over it, and `RenameWriter` writes through a rename. The core
imports no `dart:io`; native code passes `LocalFileSystem` where it needs one.
A missing path is `isNotFound` (`model/file_errors.dart`), since the disk
raises `PathNotFoundException` and memory the plain exception. Tests run on a
real temp directory (`packages/entoli_app/test/AGENTS.md`), the viewer's in
memory. `AppConfig` composes paths as plain `String`s — `dataDir` and every
helper, not `File` or `Directory` — joined with `package:path`. `exists`,
`stat` and kin are called sync — one metadata call
each, held by `avoid_slow_async_io`; the one async exception is the profile
page's linked-file check, which may sit on a stalled mount. Platform storage
answers stay in `core/platform/`.

The settings documents — `settings.json`, each project's `project.json`, each
chat's `meta.json` — are read synchronously and hot (the shell asks for the
environment per command, the registry for providers per model call): `AppData`
keeps each one decoded once read, and `Documents` holds the text it was read
from. A write is held against the document as it starts, so the next reader is
answered from it while the rename lands. The cost is that an external edit
after first read is not seen until restart. A build from before the `{at, by}`
stamps, downgraded to, drops them from `project.json` and `meta.json` on its
next write, so a peer's value wins the first sync after.

Writes go through a rename: `writeAsString` truncates then writes, so a read
between finds an empty file — the title call renames a chat while a turn
writes beside it. A serialising queue was worse: a read waiting on a write
deadlocks a widget test whose fake clock only advances on pumping. `state.json`'s changes,
moves and delete take turns (`ChatStore.updateState`), no read waits;
`conv.jsonl` appends and has its own answer.

Chats are a `ChatStore` — one implementation, `FileChatStore`, the layout no
longer varying. `DirectoryPrompts` likewise reads the config's filesystem, so a
user's own commands and agents exist on every platform; `core/platform/` builds
both once for every platform.

## Read-only directories

The skills (bundled and the user's), the agents, and a chat's `resources/` are
the app's to write and the agent's only to read; each is locked at launch or
by the write that made it. On disk between app writes the write bits are off
(files and directories), so a command can neither change nor add or remove a
file. Every write goes through `ReadOnlyDirs` (`model/read_only_dirs.dart`):
`readOnlyDirs.of(path).write(...)` unlocks, writes, relocks. `promptDirsOf`
(beside the tier walk) declares each project's prompt directories; launch
locks every project's, and a turn's shells are kept from its own. One manager
per path, since that is what serialises a path's writes — two overlapping
would have the first relock under the second. A skills directory passes
`executable: true`, its scripts arriving from embedded data without an
execute bit. Modes are set through libc's `chmod` and Windows' read-only
attribute (`packages/entoli_shell/lib/file_modes.dart`), not the `chmod`
binary, which iOS will not spawn. A tree holding one is deleted through
`deleteTree`, which unlocks it first.

It stops accidents only: the same user can `chmod` back. The guests are why it
matters — proot's fake root and iSH's root would write through — and each is
patched to leave these modes alone; see "A whole Linux under proot" in
`packages/entoli_shell/lib/AGENTS.md` and "The workspace inside the guest" in
`ios/AGENTS.md`.

## Migrations

See `on-disk-migrations.md` — "Migrations". Read it when adding a migration: the
chain, the stamp and every shipped entry are there, and with them the rule that
**a release moving anything under `<dataDir>` carries an entry in
`migrations.dart`, in the same PR as the move**.

## Projects

See `on-disk-projects.md` — "Projects". Read it when changing projects or the
workspaces: what a project is, the built-in ones, the two workspaces a turn
reaches, and how a chat is placed.
