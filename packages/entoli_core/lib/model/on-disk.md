# On-disk layout

See `AGENTS.md` for the section index. Read-only directories, migrations and projects are below.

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
out of backups and sync. `<dataDir>/sync/<deviceId>/<namespace>/` is the copy
kept here of a paired device's documents — `settings/settings.json` for its
app settings, `projectSettings/<project>.json` for a project's — out of every
backup like the rest of `sync/` (see
`packages/entoli_core/lib/model/settings/AGENTS.md`).
A paired device's chats' settings are not filed there: their replica is held in
memory alone, a mirrored chat's files being its home device's own.
`<dataDir>/sync/offline/<device>/`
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
after first read is not seen until restart.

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

**A release that moves anything under `<dataDir>` carries a migration, in the
same PR as the move.** Its entry goes in `migrations.dart`: `migrations` is a
chain, oldest first, each entry written against the layout the one above
leaves and nothing older, so a directory several releases behind runs the
entries after it in order (0.1.2 to 0.1.3 to 0.2.0 to 1.0.0) and no entry
knows every earlier shape. Name it by the version being released —
`pubspec.yaml`'s and nothing else; see "Releasing".

`<dataDir>/version` holds the release whose entry last ran — not the app's
version: a release that leaves the layout alone leaves the stamp where it was,
so it always names an entry. A data directory this launch created is stamped
at the end of the chain and runs nothing; one with no stamp is older than every
entry and runs all of them; a stamp naming no entry this build has was written
by a newer build and is left as is. `AppConfig.load` runs the chain, and so
does `restoreBackup`, a backup unpacking the layout (and stamp) of the build
that made it.

**A change to the data directory is an entry in the chain**, never a function
launch calls beside it: only the stamp records it has run. What an entry lacks
is passed to every entry, as `deleteTree` is. Beside the chain are only
`relocateDataDir` (before there is a directory to stamp; iOS's move from
Documents into the App Group) and `deleteLeftovers` (what nothing reads and no
launch waits on).

**Migration code lives in `migrations.dart` alone.** A reader knows today's
shape and a later build's (an unknown name falls back), never an earlier
one's: an entry rewrites an older file.

Three rules. **A shipped entry is never edited**: an installed copy has run it
and will not again, so a change reaches only directories that were behind.
**An entry spells its paths out** — it gets a filesystem, the data directory
and a `deleteTree` that gets past read-only directories, not an `AppConfig`,
whose `workspaceDir` answers for this build's layout, not the one being
moved. **An entry does nothing where what it moves is absent**, since it also
runs over restored backups and directories where the user deleted the path.
Two layout changes since 1.0.0 have no entry: `commands/` became `skills/` (a
private app with no released directory, so a leftover `commands/` is simply
not read) and `memory/` (created on first use, never moved).

The first entry, 8.0.0's, names the main agent: every `conv.jsonl` reply with
no author became `@athena`'s, every say addressed to nobody addressed to her
(see "The room and its participants" in
`packages/entoli_core/lib/model/room/AGENTS.md`), and each message's
`documents` map became `references`, keys in order (see "Skills and agents" in
`skills-and-agents.md`). Meaning changes are migrations as much as moves. Then: 8.4.0's
gathers what readers had been holding — settings under old names
(`opencodeEnv`, `approveCommands`, `localModelKvCacheChats`,
`useProjectMemory`), provider entries from 7.0.0 or
older, and triggers in the reminder shape; a command rule's old `writes` key
is dropped, not carried. 8.9.0's marks every paired device's name the user's
(`renamed`), since a record from before could not say, except a phone's bare
"localhost". 8.10.0's drops the palette keys (`primaryColour`,
`secondaryColour`, `cornerRadius`, `systemPalette`) from `settings.json`, the
palette being fixed. `arm64-linux` (iOS alone, whose Linux became arm64)
deletes every CLI provider, moves the roles they held to a remaining provider
and turns `providerSet` off, so the next launch asks for a provider (see "How
Settings is built" in `packages/entoli_app/lib/ui/settings/AGENTS.md`); x86
Alpine, the CLI programs and Byte Repair's cache tools are
`deleteLeftovers`', which no launch waits on. 9.10.0's gives an install with a
title model the same model for suggested replies (unset is Off).
`model-by-model-sync` drops the one hash a pair agreed for all of a provider's
hand-added models, which sync one at a time. `voice-on-device` names the
on-device provider on a voice model saved without one, and turns
hold-to-talk into voice mode opening muted. `automatic-models` writes Off
where a model setting held nothing (nothing being Automatic now).
`memory-without-index` deletes the search index each project kept beside its
memories. The last,
`byte-repair-skills`, makes the built-in Byte Repair project ordinary with its
chats and workspace, or removes it where it had none. Removing an old name
from a reader is safe against sync only because every build on the current
`SyncIdentity.protocolVersion` already writes today's name: a peer sends
`toJson`, never a file, so the day one does not, the protocol is bumped with
the reader. A `plan` record is such a change: a build before it stops decoding
at the line, so `SyncIdentity.protocolVersion` moved to 17 with it. The plan's
content is still the chat's `PLAN.md`, untouched by the record.

## Projects

A project is a directory holding its own chats, one shared workspace, and its
memories. The default project is `null` above the filesystem and
`projects/default/` below — one shape for every project, not one that is also
the data directory. `AppConfig`'s path helpers take `{String? project}`,
nothing meaning the default. `isProjectName` refuses `default`: a second way
to name it would be a second entry in every list.

A **built-in project** is shipped, not made by the user, and declared in
`builtin_project.dart` (`builtinProjects`: `anonymous`, `my-team`). It is an
ordinary project to the store (same layout, movement, chats can live there)
but `isProjectName` refuses its name, so it cannot be created, renamed or
deleted; `everyProject` offers it. What is special is what a *turn* in it may
not have, a `BuiltinProject` spec: which profile it runs under
(`ProfilePolicy`), project memory (`MemoryPolicy`), whether chats share its
workspace, which capabilities it takes away, and an optional bundled note
standing in for the instruction files. `anonymous` turns the first four off
and ships a note — its own account of an anonymous chat embedded from
`assets/prompts/projects/<project>/system/` (`tool/gen_prompts.dart`) rather
than anything on the user's disk — so context and tools that would reach
another conversation are simply absent. A turn never meets a built-in
project: `ChatRepository._turnSettings` resolves the spec to a profile, a
memory, a `sharedWorkspace` flag, a `disabled` capability set and the bundled
note, and the backend sees only those.

Two workspaces reach a turn. The project's (`<project>/workspace/`) is where
work another conversation should find goes, and is `HOME` wherever a command
gets a project home — in a guest, whose one home every project would share,
and on Android, which has no real user home — so a cloned repository, an
installed package or a `~/.gitconfig` carries over and one project is one
environment; on desktops the machine's `HOME` stands across projects and `~`
is the user's real home. The chat's own is inside the project's
(`<project>/workspace/chats/<id>/`), the directory every command starts in;
the shell keeps whatever directory a command moved to, one per chat (see
"Running the commands"). What a chat *is* — its log and attachments — stays
in `chats/`, which the agent is never given a path to. File-tool paths may
prepend `project:` (the project workspace) or `chat:` (the chat's own); `~`
follows `HOME`, so on a desktop it leaves the workspaces and is gated like any
absolute path out.

`moveChat` moves two directories; `delete` removes two.

`ChatStore` is addressed by chat id alone, so `FileChatStore` knows where a
chat is: `_locate` reads a cache `list` fills, falling back to scanning
projects. It returns a record, since "in the default project" and "nowhere
yet" are both `null` and mean opposite things to a save. Where a chat already
is beats its `ChatState.project` — a stale UI copy must not write a moved chat
back — and the field only places a chat that is nowhere yet. Reading is the
same rule: `list` and `load` stamp each chat with the directory it came from,
so one moved by hand is in its new project.

`ChatRepository.sendPrompt` resolves the project as it resolves the model,
and passes it to the backend as a `sendPrompt` parameter. A draft answers for
itself: nothing is on disk to find, and its first turn can be sent before
anything writes it.

A project name is a directory name, so `projectNameFrom` makes input safe
(the model writes paths into it) and `AppConfig.projectDir` refuses anything
not one segment under `projects/`, every project path going through it. That
refusal is `isProjectDirName` — shape alone, accepting the default's and
built-ins' names since a chat can be in one. `isProjectName` is that minus
the names the app ships, and is what names a user project: a directory that
could not have been created as a project is not listed, so a stray `.git`
beside them is not an empty project.
