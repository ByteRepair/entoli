# Entoli

Flutter (Linux/Android/iOS/macOS/Windows) ChatGPT-style UI over a coding agent. Client-side:
it calls the user's own LLM endpoints and runs commands on their machine.

The app is named Entoli, and so is everything a user can see of it: the data
directory is `~/.config/entoli` and the cache's leaf is `entoli`, overridden
by `ENTOLI_CONFIG` and `ENTOLI_CACHE`. They were `agent-chat` until just before
the first public release, renamed with no migration since nobody outside had
data in them. What still says `agent_chat` does so deliberately, being a
string nobody sees: the Dart package, the method channels, the binary.

The application id is `io.byterepair.entoli` — the Android `applicationId` and
`namespace` and the Linux `APPLICATION_ID`, all one string. Changing it makes
this a different app to Android, which is only free before a release; it is why
the Kotlin package moved with it.

## Where the rest of this is

The rest of these notes live in the directory they are about, so each one
loads when that code is being read rather than on every session. A section
named in a cross-reference is findable from this list.

- `packages/entoli_core/lib/model/AGENTS.md` — The conversation log, Threads,
  The projection, Compaction, Callbacks, and the wired skill, Goals, Carrying on
  an interrupted turn, Starting a chat, and naming it, Skills and agents, Tools
  per agent, Resending a message, Reactions, Attachments, Reminders
- `packages/entoli_core/lib/model/l10n/AGENTS.md` — The app's languages: how a
  phrase is translated, what is not, and adding a language
- `packages/entoli_core/lib/model/bot_avatar/AGENTS.md` — Bot Avatars: the
  spec an agent wears, the presets and the user's imports, the engine ported
  from Open Bot Avatar, and the editor
- `packages/entoli_app/lib/ui/sidebar/AGENTS.md` — The sidebar's list,
  Sub-sessions, Pinned chats, A chat's row menu, A chat's pull requests
- `packages/entoli_app/lib/app/marketplace/AGENTS.md` — The marketplace page
- `packages/entoli_app/lib/ui/skills/AGENTS.md` — The skill page: where a skill
  comes from and what the page offers (Edit, Install), New skill and the skill
  explorer
- `packages/entoli_core/lib/agent/AGENTS.md` — The agent loop, Tools,
  Background jobs, Running a command yourself, Approvals, Questions, Connectors,
  Hearing what was left running, Sub-agents, Their own transcripts, Following
  one while it runs, Carrying one on, Sub-sessions, Web search, The browser (the tools), Images, Attachments, Skills, The
  room's roster, Compaction, The plan, The task list, Memory
- `packages/entoli_core/lib/agent/integrations/AGENTS.md` — Integrations:
  the classes, behind a skill, sub-integrations, one source per device,
  switched on and granted, settings, External Files, per agent
- `packages/entoli_core/lib/agent/mcp/AGENTS.md` — MCP servers: one standard
  behind an interface, the servers and their levels, a server in a turn,
  asking the user, prompts, signing in, what travels
- `packages/entoli_core/lib/agent/llm/AGENTS.md` — Reaching a provider, A live
  conversation, Streaming transcription, How long a reply may be, How much of an allowance is spent, Errors, and how long
  the UI waits
- `packages/entoli_app/lib/data/builtin/llm/AGENTS.md` — A program in the
  model's place (the CLI providers)
- `packages/entoli_app/lib/data/sync/AGENTS.md` — The threat model, the
  handshake, the framing layer, two rendezvous transports, the peer
  connection, the SyncHub, mirroring a chat, keeping one offline, meeting
  through iCloud, driving a turn from the other end, what the Sync page can do
  about a peer, secrets at rest
- `packages/entoli_app/lib/data/local/AGENTS.md` — The startup tools,
  Running a model on the device
- `android/AGENTS.md` — Staying alive off screen, The workspaces in the Files
  app, Being the assistant, Waking for a trigger, The app icon, The debug
  build's own
- `ios/AGENTS.md` — The icon, Export compliance, Privacy declarations, Why no host shell, The iSH driver, The rootfs, Running off screen, The SwiftUI host, The menu bar,
  The workspace inside the guest, The workspaces in the Files app, Shortcuts
- `macos/AGENTS.md` — Why no sandbox, The entitlements, What a command runs on,
  The menu bar, The SwiftUI host, Shortcuts, Closing the window during a turn,
  What is absent, and honestly so, Voice mode, The icon, The DMG, Tests on
  this host
- `macos/Runner/entoli.icon/AGENTS.md` — the app icon's Icon Composer package:
  the layers, what the build does with them, and the Liquid Glass format notes
- `windows/AGENTS.md` — The exe and its icon, The MSI, What is absent, and
  honestly so, and nothing Windows runs on this host
- `packages/entoli_core/lib/model/room/AGENTS.md` — The room and its
  participants, The contract between direct and Omada chats, When a turn is
  over, Automatic retry rounds
- `packages/entoli_app/lib/ui/chat/AGENTS.md` — What the turn's extraction kept,
  Replying to a passage, A command the user ran, A goal, on screen, The task
  list, on screen, A chat whose home device is elsewhere, The chats kept in
  memory, What is running, on screen, The agent's browser, on screen, A shared
  chat, The chat page
- `packages/entoli_core/lib/view/chat/AGENTS.md` — Thinking and tool runs,
  Selecting a reply, and copying it, How a reply is set, Formulas, Code blocks,
  A compact turn, and its divider, The plan, on screen, The scrolling list
- `packages/entoli_core/lib/transcript/AGENTS.md` — Activities, on screen (the
  transcript core), Background jobs, in the reply, Cards (what a tool result
  shows the user beside what the model reads)
- `packages/entoli_share_viewer/AGENTS.md` — The shared-chat viewer: the web
  page a share link opens where the app is not installed, the app's code over
  an in-memory disk
- `packages/entoli_voice/lib/AGENTS.md` — Voice mode, Live calls, What listens
  and what speaks, The Android system engines, Which language it is asked in, Ending the utterance,
  What counts as being spoken to, One listener, two engines, Mute is the user,
  not the conversation, Per side, not per session, The Kotlin, Where the models
  live, Hearing and speaking
- `packages/entoli_files/lib/AGENTS.md` — The choosers, The hand-offs, A
  backup's way out
- `packages/entoli_links/lib/AGENTS.md` — Opening links and receiving
  incoming ones: the launcher, the in-app sign-in browser, the incoming stream
- `packages/entoli_share/lib/AGENTS.md` — The share sheet a chat's share
  link leaves through
- `packages/entoli_scanner/lib/AGENTS.md` — The camera that reads a pairing
  code
- `packages/entoli_webview/lib/AGENTS.md` — The in-app web view a link and
  a phone's artifact open in
- `packages/entoli_sync_transport/lib/AGENTS.md` — The WebRTC data channel
  sync runs over
- `packages/entoli_shell/lib/AGENTS.md` — Running the commands (the local
  shell), Bundled tools, A whole Linux under proot
- `packages/entoli_browser/lib/AGENTS.md` — The agent's browser: launching
  it, Helium, hidden, the view and input, On Android, On iOS, the file
  chooser, Downloads
- `packages/entoli_integrations/lib/AGENTS.md` — The integrations' platform
  halves: one Pigeon contract per platform's integration, Android's
  permissions, Apple Events on macOS, Linux's Evolution and MPRIS, the
  accounts over IMAP and CalDAV where a platform has no source
- `packages/entoli_menu/lib/AGENTS.md` — The menu bar on macOS and iPadOS:
  the core's port, the Pigeon contract, the SwiftUI commands and their traps
- `packages/entoli_cloud/lib/AGENTS.md` — The user's iCloud, which their
  devices pair and dial each other through: the CloudKit zone, pushes
- `packages/entoli_paths/lib/AGENTS.md` — Where the app's data lives: the
  data and cache directories on each platform, iOS's App Group
- `packages/entoli_app/lib/ui/voice/AGENTS.md` — Reading one message out,
  Dictating into the composer, The dock, Touch to speak, Taking turns, How a
  session talks
- `packages/entoli_core/lib/view/workspace/AGENTS.md` — The workspace explorer
- `packages/entoli_app/lib/ui/share/AGENTS.md` — Sharing to Entoli
- `packages/entoli_app/lib/ui/AGENTS.md` — Opening a link, Links into Entoli,
  The theme (Morning Edition, the design rules every change follows), One
  control per look, What the settings page can change about it, The keyboard and
  the caret, The app's commands, The menu bar, The composer and the page bars
- `packages/entoli_app/lib/ui/settings/AGENTS.md` — How Settings is built,
  Setting overrides, Work folders, What the app is, Backing it all up
- `packages/entoli_app/lib/ui/widgets/AGENTS.md` — Shared UI, A catalog of
  things to download, The model catalog
- `packages/entoli_core/lib/view/widgets/AGENTS.md` — Shared UI (the core's
  widgets), Notices, The side panel frame
- `.github/workflows/AGENTS.md` — Releasing
- `tool/linux/AGENTS.md` — The Linux AppImage
- `packages/entoli_app/test/AGENTS.md` — how the tests are written and what they
  fake
- `docs/AGENTS.md` — how the user-facing docs in `docs/` are written

## Architecture

One backend, `BuiltinBackend` — the built-in agent, running in this process. No
server, no Python, nothing to install. `AgentBackend` stays as an interface so
the UI and repository can be tested against `FakeBackend`.

It is called *builtin* rather than *miniswe* because the loop is no longer
mini-swe-agent's in any sense a name should claim: see "The agent loop" for what
is still shared and what is not. `built-in` was the word when there were two
backends and one of them was an OpenCode server; with one backend it contrasts
with nothing either, which is why nothing user-facing names it at all.

- `conv.jsonl` is the source of truth, and it is a log rather than a document.
  `ChatRoom` (`packages/entoli_core/lib/model/room/`, held by the
  `ChatController` notifier) appends a turn's events to it as they arrive;
  `ChatRepository` resolves which model runs and owns rewinding. Context is
  re-injected only when a turn is resent — otherwise the agent's own session
  carries it.
- The agent runs **on top of** Entoli. Skills and agents are Entoli's,
  resolved where the message is composed and recorded on it, so the model reads
  the same words on every reading of the conversation.

### The core

`packages/entoli_core/` is a chat without a platform: what a conversation is,
how it is kept, how a turn runs, and how it is drawn, for any front end to
run. The app is one front end and the share viewer another; the core reaches
neither, no adapter, and no plugin. What a front end alone can do — a disk, a microphone, a shell — the
core asks for through an interface an adapter implements and the front end
binds at its root (the filesystem, for one, is handed to `AppConfig`). The
interface of every adapter lives here too, the ones only the app binds (file
picking, the share sheet, the menu bar) among them, since an adapter depends
on the core and on nothing else of Entoli's. It is
a package because Flutter bundles the assets of every package a build depends
on, so a front end has only what it chose.

Its `lib/` is five layers, each importing only those before it:

- **`model/`** — the terms: the conversation log, chats, projects, settings,
  the room a turn runs in, `AppConfig` and the migrations, and the interfaces
  the rest is bound through.
- **`store/`** — the disk under them: `FileChatStore`, packing and unpacking a
  shared chat, the zip walk, the skills on disk and the sub-agents' logs.
- **`agent/`** — the turn: the loop, its tools, the approval gate, memory,
  and the model calls, which are HTTP (`http.Client()`, so a browser's in a
  browser; the app runs under `http.runWithClient` with its TLS client). What
  runs a command is the `Shell` interface in `model/`, and the folders a
  sandbox grants are its `SandboxFolders`; the shells, the sandboxes and the
  CLI providers that run a program in the model's place stay with the
  platform that has processes.
- **`transcript/`** — what is drawn, as state: messages, activities, chapters,
  and the ports a host binds (`TranscriptHost`, the hand-offs, storage). No
  Flutter library but `foundation`.
- **`view/`** — the drawing: the conversation, its widgets, the workspace
  explorer, the theme and the fonts. The fonts are the package's assets, so a
  family is named `packages/entoli_core/<family>` (`view/fonts.dart`).

No path exists in both the core and the app, so a path names one file. The
app, the core, the adapters and the viewer are one pub workspace with one
`pubspec.lock`.

### The adapters

`packages/entoli_<capability>/` is one platform capability: the core's
interfaces for it implemented with the Flutter plugins it takes, and nothing
else — voice, files, links, share, scanner, webview, sync_transport, shell,
paths, menu, browser, integrations, cloud. An adapter depends on the core and its plugins, never
on a front end, and on another adapter only where it builds on one. It may
carry a plugin that only registers itself and that no Dart imports:
`cryptography_flutter` in `entoli_sync_transport`, which puts the platform's
own ciphers under `cryptography`. Its notes are in its `lib/AGENTS.md`,
listed above.

### The two front ends

A front end is the composition: it depends on the core and the adapters it
chose, and binds every interface at its root, in one place.

- **The app** (`packages/entoli_app/`) binds them in `AppSession`
  (`app_root.dart`), with `providers.dart` declaring the app's own ports and
  `core/platform/` building each platform's implementations. Beside the
  binding it is the pages and widgets (`ui/`), their controllers (`app/`), and
  what only the app runs (`data/`): sync, the secrets, the triggers, the models
  on the device and the CLI providers. It takes every adapter.
- **The viewer** (`packages/entoli_share_viewer/`) is the core in a browser,
  read-only. It takes the one adapter that builds for the web and is worth
  taking, `entoli_links`, and implements the rest of what it needs itself;
  see its `AGENTS.md`.

Two tests hold this: `test/core/plugin_boundary_test.dart` walks the
pubspecs — the core reaches no plugin, and a front end reaches one only
through an adapter it chose — and `test/core/bindings_test.dart` checks that
every port the core declares unbound (a provider throwing
`UnimplementedError`) is bound in each front end's composition and in the test
harness, and every port of the app's in `AppSession`. Both, and the import
graph's, are the root's own `test/`, since they read the whole workspace.

### The app package

The app is a package, `entoli_app`. The root package, `agent_chat`, holds only
what has to be the app's own: `main.dart`, which starts `EntoliApp`, and the
platform runners, which answer the `agent_chat/*` channels the package's Dart
calls.

The app's id, `io.byterepair.entoli`, is `APP_ID`: a `--dart-define` that
`appId` (`brand.dart`) reads, and the same setting in
`ios/Flutter/AppId.xcconfig` and `macos/Runner/Configs/AppInfo.xcconfig`, which
must agree. It names the Apple bundle ids, App Group and iCloud container, and
the Linux keyring schema and file-type entry; its last part, `appName`, names
the desktop data and cache directories.

The version About shows (`assets/version.json`) is the root's, since it comes
from the root's pubspec; the package's own assets are named
`packages/entoli_app/assets/…`.

In the notes, `main` means the app's composition: `AppSession.start` and
`AgentChatApp` in `app_root.dart`. A subclass of `EntoliApp` can bind its own
providers over the session's (`EntoliApp.overrides`), which every session it
starts takes, a restore's included.

### Imports point one way

No file in any `lib/` reaches itself through its imports, each of the
core's layers imports nothing of those after it, the app's `data/` nothing of
`app/` or `ui/` and `app/` nothing of `ui/`, and the core nothing of the app;
`test/core/import_graph_test.dart` fails on the first file that does.
`app/` is the core `ui/` renders — the chat controllers, each surface's
model (state and actions), the app's actions and destinations, the menu
bar's layout — and imports no Flutter library but `foundation`, so how
anything looks is `ui/`'s alone. A cycle
is a file that is both something others build on and a user of those
builders, and each place it could happen is held apart the same few ways:

- **A base apart from its catalogue.** `ToolActivity` is the base; the list
  of every tool is `transcript/activities/catalog.dart`, above the tools.
- **State apart from a widget.** The open chat and project are
  `ui/selection.dart`, which every page reads and none of them owns.
- **An interface where the concrete is above.** A tool's `Turn` holds
  `SubAgents`; the runner, which is the agent loop the tools sit under,
  implements it and the backend binds it.
- **A composite over an abstraction, bound at the root.** A reply is made of
  activities and a sub-agent's activity draws a reply; the reply depends on
  `ActivityCatalog`, which `main` binds the way it binds every port in
  `providers.dart`.
- **A route where two pages open each other.** Settings shows the welcome
  tour, which opens Settings by `settingsRoute`; `appRoute` builds the page.

### On-disk layout

`<dataDir>/projects/<project>/` holds `chats/`, `workspace/` and `memory/`, the
project's memories beside what its chats share, and `project.json` — the
project's own overrides: the temporary-chat TTL, the command environment its
chats run under, whether it keeps an auto-memory store of its own, and its work
folders (`writableDirs`), the machine paths every turn in it may write to — kept
here although they are this machine's, a path from elsewhere granting nothing
(see "Work folders" in `packages/entoli_app/lib/ui/settings/AGENTS.md`). A chat
is `chats/<chat-id>/` with `state.json`, `conv.jsonl`, `meta.json`, `sm.json`
(where its dynamic cards were moved to), `inbox.json` (what background work
reported that the agent has not heard yet, created on first use), `resources/`
and `subagents/` in it;
where its commands run is `workspace/chats/<chat-id>/`, inside the workspace the
project shares rather than beside the conversation. Every project is a directory
under `projects/`, the default one included.
`<dataDir>/projects/<project>/skills/<name>/` is a skill — a directory with a
`SKILL.md` and the files it runs with, not a single file, the frontmatter held
to the Agent Skills spec (see "Skills and agents" in
`packages/entoli_core/lib/model/AGENTS.md`; a folder that does not conform is
skipped at load and said on the view page) — and
`<dataDir>/projects/<project>/agents/*.md` are that project's agents. The
default project's skills and agents are the base set every other project
inherits; another project's own replace a same-named default entry for that
project alone. An Omada-on project has My Team's rung between the two: its
agents are the default set, My Team's on top, its own above those — the chain
`default` < `my-team` < the project, and only for agents, since My Team ships no
skills. The bundled skills and agents live in the binary:
`tool/gen_bundled_skills.dart` writes them, build-time, from
`assets/prompts/projects/<project>/` — the locally written skills and agents —
into `packages/entoli_core/lib/model/bundled_skill_data.dart`, tagged with the
project they belong to, so the library the model reads cannot be poisoned from
the skills directory and a project sees only what it is meant to.

**The presets are the local skills; the fork's skills are the marketplace's.**
The skills that used to be bundled from `ByteRepair/skills` releases move out
with the marketplace: the marketplace repo carries the skills tree as a
submodule pinned at a release tag and imports its entries into `data/skills/`
there (see the marketplace repo's notes). What a release ships is the fork's
decision — its `RELEASE_EXCLUDED` and `tool/release.sh` — and the marketplace
imports it; the app bundles none of it, the Skills tab serves those entries
internally, and the user installs what they want. The one locally written skill
carrying a licence files it in its own directory, and a skill's licence is
registered per skill for the licence page (see "What the app is" in
`packages/entoli_app/lib/ui/settings/AGENTS.md`); a file that is not text at all
— a font, an archive — is embedded base64 beside its text siblings
(`BundledPromptFile.binary`), which the self-heal and the export read back as
bytes. `<dataDir>/projects/<project>/skills-bundled/` is a read-only copy of
that project's bundled skills on disk, there only so `bash` can reach a skill's
scripts (which want a real base directory); it is self-healed from the embedded
data at startup — a file that drifted is re-written by checksum, and a stray the
embedded data does not name is deleted. It is beside `skills/` rather than in
it, so deleting one's own skill does not reach the presets. `settings.json`
holds the app-level model default, the title model, the classifier model,
`approveMode`, `environment`, `appTheme` and `llmProviders`, whose entries carry
no key: the provider API keys and the TURN password live in the secret store
beside the sync identity (`AppSecrets`), which is what keeps them out of
`settings.json` and out of a backup zip unless Settings > Data > Include
provider keys is on; and the user's global `AGENTS.md`, the instructions that
reach every turn in every user project, beside it. `<dataDir>/reminders.json` is
the user's triggers — reminders generalized to schedule, timer and file sources
— one JSON list; the boot receiver reads it with no engine running, which is why
writes go through a rename. The file name is the reminder's and stayed, a rename
being a migration. `<dataDir>/instruction_files.json` is the instruction files a
desktop user linked by path and which projects switched each off — out of
backups and sync, being this machine's paths; see "Workspace instructions" in
`packages/entoli_core/lib/agent/AGENTS.md`. `<dataDir>/sync/offline/<device>/`
is the chats kept of a paired device, laid out as `projects/` with a `copies/`
ledger beside it; see "A chat kept offline" in
`packages/entoli_app/lib/data/sync/AGENTS.md`. `<dataDir>/integrations.json` is
which of this device's integrations the user switched on, and what was filled in
for those that sign in to an account, its passwords in the secret store — out of
backups and sync, like the instruction files; see
`packages/entoli_core/lib/agent/integrations/AGENTS.md`.
`<dataDir>/mcp_versions.json` is the protocol version some MCP servers speak,
kept so the next connection begins in it, machine-local too; see
`packages/entoli_core/lib/agent/mcp/AGENTS.md`.
`<dataDir>/bot_avatars.json` is the Bot Avatar definitions the user imported,
one JSON list, offered in the avatar editor beside the presets; see
`packages/entoli_core/lib/model/bot_avatar/AGENTS.md`. `<dataDir>/models.json`
is models.dev trimmed to what the app reads, a cache refetched daily — see "The
model catalog" in `packages/entoli_app/lib/ui/widgets/AGENTS.md`. Data dir:
`$ENTOLI_CONFIG` if set, else `~/.config/entoli` (desktop), app-private storage
(Android), and the App Group's container (iOS); see
`packages/entoli_paths/lib/AGENTS.md`. `AppConfig` is not the only thing that
knows this layout: `WorkspaceProvider` reads the workspace half of it in Kotlin,
because Android's Files app asks with no engine running. See "The workspaces in
the Files app".

The filesystem is a `FileSystem` from `package:file`, which `AppConfig` holds as
`fs` and hands to whatever reads or writes under the data directory: the disk
wherever the app runs, memory in the share viewer, a browser having no disk.
Inside a widget it is `fileSystemProvider`, and the workspace explorer's reads
and writes are `Workspace` over it; writing through a rename is
`RenameWriter`'s. The core imports no `dart:io`. The app's native code — the
shells, the sandboxes, the guests, a backup's streams — is on the machine by
definition and passes `LocalFileSystem` where it needs one. A missing path is
`isNotFound` (`model/file_errors.dart`), since the disk raises dart:io's
`PathNotFoundException` and memory the plain exception. A test runs on a real
temp directory (see `packages/entoli_app/test/AGENTS.md`), the viewer's in
memory. `AppConfig` composes path names: `dataDir` and every helper are plain
`String`s rather than `File` and `Directory`, joined with `package:path`.
`exists`, `stat` and their kin are called sync — one metadata call each — which
`avoid_slow_async_io` holds the code to; the one async exception is the profile
page's check of linked files, which may sit on a stalled mount. Where this
platform keeps things is the one question it does not answer, and that stays in
`core/platform/`.

`AppSettings.load` and `ProjectSettings.load` are synchronous and hot — the
shell asks for the environment on every command and the registry for the
providers on every model call — so `Documents` holds those two kinds of small
JSON file in memory, each read the first time it is asked for and written
through on save, the copy first, so a read on the line after a save sees it
while the rename is still landing. Nothing else gets a copy; everything else
reads through, async. The cost is that a file edited behind the app's back
after its first read is not picked up until a restart.

Writes go through a rename. `writeAsString` truncates and only then writes, so a
read landing between the two finds an empty file — and the title call renames a
chat while a turn is writing beside it. A serialising queue was the other answer
and a worse one: it made a read wait on a write, which deadlocks a widget test
where only pumping advances the fake clock. A chat's `state.json` has both: its
changes, moves and delete take turns (`ChatStore.updateState`), so none lands
inside another, and no read waits for them. This is for the documents;
`conv.jsonl` is appended to and has its own answer to the same hazard.

Chats are a `ChatStore` — a whole store rather than four calls — and there is
one implementation, `FileChatStore`, because the layout no longer varies.
`DirectoryPrompts` is the same: it reads the config's filesystem, so the user's
own commands and agents exist on every platform. Neither is chosen per platform
any more; `core/platform/` builds both once.

### Read-only directories

Some directories are the app's to write and the agent's only to read: the
skills (bundled and the user's), the agents, and a chat's `resources/`, each
locked at launch or by the write that made it. They are read-only on disk
between the app's own writes — write bits off, files and
directories alike, so a command can neither change a file nor add or remove
one — and every write goes through `ReadOnlyDirs` (`model/read_only_dirs.dart`):
`readOnlyDirs.of(path).write(...)` unlocks, writes and relocks. Which prompt
directories a project has is declared once, `promptDirsOf` beside the tier
walk: launch locks every project's, and a turn's shells are kept from its
own. One manager per
path, because that is what serialises a path's writes; two overlapping would
have the first relock under the second. A skills directory passes
`executable: true`, since its scripts arrive from embedded data with no
execute bit. The modes are set through libc's `chmod` and Windows' read-only
attribute (`packages/entoli_shell/lib/file_modes.dart`), not the `chmod`
binary, which iOS
will not spawn. A tree that holds one is deleted through `deleteTree`, which
unlocks it first.

What it stops is an accident: on the machine itself the same user can `chmod`
it back. The guests are the reason it matters — proot's fake root and iSH's
root would otherwise write straight through — and each is patched to leave
these modes alone; see "A whole Linux under proot" in
`packages/entoli_shell/lib/AGENTS.md`
and "The workspace inside the guest" in `ios/AGENTS.md`.

### Migrations

**A release that moves anything under `<dataDir>` carries a migration, in the
same PR as the move.** `packages/entoli_core/lib/model/migrations.dart` is where
it goes: `migrations` is a chain, oldest first, and each entry is written
against the layout the entry above it leaves and nothing older. A directory
several releases behind is brought up by running the entries after it in order —
0.1.2 to 0.1.3 to 0.2.0 to 1.0.0 — so no entry has to know every shape the
directory has ever had. Name it by the version being released, which is
`pubspec.yaml`'s and nothing else; see "Releasing".

`<dataDir>/version` holds the release whose entry last ran. It is not the app's
version: a release that leaves the layout alone leaves this where it was, so
what it names is always an entry in the chain. A data directory this launch
created is stamped with the end of the chain and nothing runs over it; one with
no stamp at all is older than every entry and gets the lot. A stamp naming no
entry this build has is a directory written by a newer build, and it is left
exactly as it is. `AppConfig.load` runs the chain, and so does `restoreBackup` —
a backup unpacks the layout of the build that made it, stamp included.

**A change to the data directory is an entry in the chain**, never a function
launch calls beside it: the stamp is what says it has run, and a restored backup
gets it too. What an entry lacks is passed to every entry, as `deleteTree` is.
Beside the chain are only `relocateDataDir`, which runs before there is a
directory to stamp, and `deleteLeftovers`, which deletes what nothing reads and
no launch should wait on.

**Migration code lives in `migrations.dart` and nowhere else.** A reader
knows today's shape and a later build's (an unknown name falls back), never
an earlier one's: a file in an older shape is rewritten by an entry instead.
A move of the data directory itself, which happens before there is a
directory to stamp, is there too, beside the chain rather than in it:
`relocateDataDir`, which iOS calls to move its data from Documents into the
App Group.

Three rules for writing one. **An entry that has shipped is never edited**: an
installed copy has already run it and will not run it again, so a change reaches
only the directories that were behind. **An entry spells its paths out** — it is
handed a filesystem, the data directory and a `deleteTree` that gets past
read-only directories, rather than an `AppConfig`, for that reason, since `workspaceDir` answers for the layout this build has and an entry
is about one that is gone. **An entry does nothing where what it moves is not
there**, because it also runs over restored backups and over directories where
the user deleted whatever it was looking for. Two things have changed the layout
since 1.0.0 without an entry: the user's `commands/` became `skills/` — a
private app with no released directory to carry forward, so a `commands/` left
on disk is not read rather than migrated — and `memory/`, a directory created on
first use rather than moved. The first entry is 8.0.0's, which names the main
agent: every `conv.jsonl` reply with no author became `@athena`'s and every say
addressed to nobody was addressed to her (see "The room and its participants" in
`packages/entoli_core/lib/model/room/AGENTS.md`), and every message's
`documents` map became `references`, its keys in order (see "Skills and agents"
in `packages/entoli_core/lib/model/AGENTS.md`). A change of meaning in the log
is a migration as much as a move is, so the reader is never left holding a
fallback for the old shape. 8.4.0's entry gathered what the readers had been
holding: settings under the names they had before (`opencodeEnv`,
`approveCommands`, `localModelKvCacheChats`, `useProjectMemory`), provider
entries from 7.0.0 or older, and triggers in the reminder shape. A command
rule's old `writes` key, reset rather than carried over, it drops. 8.9.0's marks
every paired device's name the user's (`renamed`), since a record from before
could not say, except a phone's bare "localhost". 8.10.0's drops the palette
keys (`primaryColour`, `secondaryColour`, `cornerRadius`, `systemPalette`) from
`settings.json`, the palette being fixed. `arm64-linux` runs on iOS alone, whose
Linux became an arm64 one: it deletes every CLI provider, moves the roles they
held to a provider that is left, and turns `providerSet` off, so the next launch
asks for a provider (see "How Settings is built" in
`packages/entoli_app/lib/ui/settings/AGENTS.md`). The x86 Alpine and the CLI
programs are `deleteLeftovers`', beside the chain, which no launch waits on.
The tools Byte Repair's setup put in the cache are `deleteLeftovers`' too.
9.10.0's gives an install with a title model the same model for suggested
replies, unset being Off. `model-by-model-sync` drops the one hash a pair had
agreed for all of a provider's hand-added models, which now sync one at a time.
`voice-on-device` names the on-device provider on a voice model that was saved
with none, and turns holding a button to talk into voice mode opening muted.
`automatic-models` writes Off where a model setting holding nothing meant it,
nothing being Automatic now. `memory-without-index` deletes the search index each
project kept beside its memories. The last, `byte-repair-skills`, makes the
built-in Byte Repair project an ordinary one with its chats and workspace, or
removes it where it had none. Taking an old name out of a reader is safe
against sync only because every build on the current
`SyncIdentity.protocolVersion` already writes today's name: a peer sends
`toJson`, never a file, so the day one does not, the protocol is bumped with the
reader.

### Artifacts

`chats/<id>/artifacts/<artifact-id>/` holds the files the model published,
copied from its workspace at the moment it called the `artifact` tool, with the
base stylesheet (`packages/entoli_core/lib/model/artifact_style.dart`) injected
into the entry file **at publish time**. That timing is the one load-bearing
fact: the desktop opener serves the directory itself over `file://`, so the
entry file on disk must already be the whole page — the model's `read` tool and
every future reader see the same styled file, and a temp copy at open time would
break every relative reference to the files beside it. The phones still layer
their runtime path (an HTTP server on loopback under the in-app web view,
`entoli_webview`) over the same injected copy, where the marker makes the second
injection a no-op.
Artifacts published before the injection moved open unstyled on desktop until
the model re-publishes them.

An artifact of a mirrored chat has no local directory to open: the sync hub
carries the whole artifact as one zip over the ordinary resource channel (see
"Attachments" in `packages/entoli_app/lib/data/sync/AGENTS.md`),
`unzipRemoteArtifact` writes it to a temp directory, and the local paths above
take it from there. That staging is a port (`RemoteArtifacts` under
`core/platform/`, the hub reached through a one-method interface), not a page:
it owns the temp directories' lifecycle, where the previous one for the same
chat and artifact goes only when the next one has checked out. A re-publish
invalidates the fetched zip the moment its record lands.

### Projects

A project is a directory holding its own chats, one workspace they share, and
its memories.
The default project is `null` above the filesystem and `projects/default/` below
it — one shape for every project rather than one project that is also the data
directory. `AppConfig`'s path helpers all take `{String? project}`, and passing
nothing means the default. `isProjectName` refuses `default` for the same
reason: a second way to name it would be a second entry for it in every list.

A **built-in project** is a directory the app ships rather than the user makes,
declared in `builtin_project.dart` (`builtinProjects`, today `anonymous`,
and `my-team`).
It is a project in every respect that matters to the store — same layout, same
movement, a chat can be in one — but its name is refused by `isProjectName`, so
it cannot be created, renamed or deleted, and `everyProject` is where it is
offered. What is special about it is what a *turn* in it may not have, and that
 is a `BuiltinProject` spec: which profile it runs under (`ProfilePolicy`),
 whether project memory runs (`MemoryPolicy`), whether its workspace is shared
 between its chats, which capabilities it takes away, and, where it ships
 one, a note that stands in for the instruction files. `anonymous` turns all
 of the first four off and is the one that ships a note: no profile, no
 memory, a workspace it does not share, and its own account of what an
 anonymous chat is, embedded at build time from
 `assets/prompts/projects/<project>/system/` (`tool/gen_prompts.dart`) rather
 than anything on the user's disk —
 so the context and tools that would reach another conversation are simply not
 there. A turn never meets a built-in project itself:
 `ChatRepository._turnSettings` resolves the spec into a profile, a memory, a
 `sharedWorkspace` flag, a `disabled` capability set and the bundled note, and
 the backend sees only those.

Two workspaces reach a turn, and they answer different questions. The project's
(`<project>/workspace/`) is where work another conversation should find goes,
and it is the `HOME` of every command where a command gets a project's home at
all — inside a guest, whose own home is one directory every project would
share, and on Android, where the app has no real user home to give — so a
repository cloned, a package installed or a `~/.gitconfig` written by one
conversation is already there for the next, and one project is one environment;
on the desktops the machine's own `HOME` stands, shared by every project, and
`~` in a command is the user's real home. The chat's own is a folder *inside*
the project's (`<project>/workspace/chats/<id>/`) and is the working directory
every command starts in — the shell that runs them keeps whatever directory a
command moved it to, one per chat; see "Running the commands". What a chat *is*
— the log, and what was attached to it — stays in `chats/`, which the agent is
never given a path to. A file-tool path may be prefixed `project:` to name the
project's workspace explicitly or `chat:` to name the chat's own; `~` follows
`HOME`, so on a desktop it lands past the workspaces and is gated like any
absolute path out.

`moveChat` therefore moves two directories, and `delete` removes two.

`ChatStore` is addressed by chat id alone, so `FileChatStore` is what knows
where a chat is: `_locate` answers from a cache that `list` fills, and falls
back to looking for the id under each project. It returns a record rather than a
name because "in the default project" and "nowhere yet" are both `null` and mean
opposite things to a save. Where a chat already is wins over what its
`ChatState.project` says — a UI copy held from before a move must not write the
chat back where it used to be — and the field only decides where a chat that is
nowhere yet goes. Reading is the same rule: `list` and `load` stamp each chat
with the directory it came out of, so one moved by hand is in the project it was
moved to.

`ChatRepository.sendPrompt` resolves the project the way it resolves the model,
and it travels to the backend as a `sendPrompt` parameter. A draft answers for
itself: it is not on disk to be found, and its first turn can be sent before
anything has written it.

The sidebar shows one project at a time. `chatListProvider` holds every chat, in
every project — the store reads them all in one pass — and the sidebar filters
on `selectedProjectProvider`, which is also where a new chat goes. Switching
projects clears the selected chat, since it is no longer in the list.

A project name is a directory name, so `projectNameFrom` makes what was typed
safe to be one — the model writes paths into it — and `AppConfig.projectDir`
refuses anything that is not one segment under `projects/`, since every
project-scoped path is built through it. That refusal is `isProjectDirName`,
the shape alone; the default project's and the built-ins' names have it too, a
chat can be in one, so path construction accepts them. `isProjectName` is the
shape minus the names the app ships — the default's and the built-ins' — and is
where a user names a project: a directory that could not have been created as a
project is not listed as one, so a stray `.git` beside them is not a project
with no chats in it.

## The automatic update

A desktop build replaces itself with the release the newest tag names. The tag
comes from `https://github.com/ByteRepair/entoli/releases/latest` — the page's
own URL, the tag read out of where its redirect lands, no API and no rate
limit — and is compared against the running version by
`versionIsNewer`. Everything is
`packages/entoli_core/lib/model/app_update.dart` and
`core/platform/update.dart`: the pure decisions (repo, the three asset names,
the comparison) in the domain, the platform half — where a download is staged
and what putting a build in place means here — behind `AppUpdateHost`.

The switch is Settings > General > Update, one app-level bool in
`settings.json`, **on by default and written only when off**, so a settings
file from before it says nothing and gets the on default. The row shows on
exactly the platforms the port serves — `appUpdateHostProvider`, overridden in
`main` beside the rest of the platform ports; `UnavailableAppUpdateHost`
everywhere else, which is why no phone sees a row. The check itself runs in
`main` at startup, unawaited: the tag is a network round trip and a release a
download, and nothing waits on either.

What "put in place of this one" means is the one thing the platforms disagree
about:

- **Linux renames the AppImage file over `$APPIMAGE`**, the one this process
  runs from. POSIX takes a name out from under a running binary; the old inode
  keeps this process alive, and the next launch execs the new file.
- **macOS swaps the bundle.** The image mounts for the `.app` inside it, which
  `ditto` copies beside the running bundle — the engine directory checked
  non-empty first, since a swap is the whole of the app — and one
  `renamex_np(RENAME_SWAP)` exchanges the two, so there is no moment with no
  app at the path. Two renames are the fallback where the swap is refused,
  the old put back if the second fails. The aside stays for the stale sweep a
  day later, which sweeps nothing while the bundle's own path is missing. A
  bundle whose directory cannot be written — a mounted image, a translocated
  copy, a non-admin `/Applications` — checks nothing, and neither does a
  trigger's wake (`ENTOLI_WAKE`), which quits before a download could finish.
- **Windows installs over itself.** A running exe cannot be renamed and the
  release ships an installer, so the check arms one: a detached PowerShell
  waits for this process to exit, then starts `msiexec /i "<pid>-entoli-installer.msi"
  /qn /norestart /l*v "msi.log"` under `Start-Process -Verb RunAs` — the paths
  quoted, since a profile path may hold a space, and only from the installed
  exe under Program Files, so a local build never arms one —
  the UAC prompt the user sees at quit. RunAs is what raises it: silent mode
  suppresses the elevation prompt itself, and a per-machine install that
  cannot ask fails with nothing to say so. The next launch is the installed
  upgrade.

Nothing is put in place before the download has arrived whole — the bytes are
counted against the length the response declared, the one truncation being the
one that arrives as success — and a check that dies at any point takes its own
staging back. The check runs once per process, not once per session: a restart
a restore builds is this process still running, and a second check would arm a
second Windows exit-waiter over the first's. A debug or profile build checks
nothing, a Linux not running from an AppImage checks nothing, and a check
whose network is not there gets one `logFailure` line and no second try.

## Saying what it did

**Anything the app catches and carries on from gets a line.** Not a trace of
what it is doing — a line where something did not work and the user cannot see
it any other way. A failure that is caught and dropped, and there are good
reasons to drop most of them, is otherwise indistinguishable from nothing
having happened: sync shipped with nine such places and "it will not pair"
came with nothing at all to go on, in a log or on screen.

**An error the user or the model sees says where it came from**: a provider's
by name and id, a connector's, a paired device's. The source's owner names it
where its errors leave it, never each message by hand; see "Errors, and how
long the UI waits" in `packages/entoli_core/lib/agent/llm/AGENTS.md`.

`logFailure` in `packages/entoli_core/lib/model/log.dart` is how: a `[tag]`
prefix naming the layer, one line, the reason and enough to say which thing it
was about. Nothing calls `debugPrint` directly, so a log reads the same whoever
it is sent to. `syncLog` is a wrapper over it, since nine call sites read better
for one.

Three rules for what goes in one.

**Failures, not traffic.** A log of everything that happened is unreadable and
nobody sends it. What earns a line is the arm nothing draws: a send that
threw, a file that would not parse, a request nobody answered, a plugin that
refused.

**Nothing that should not leave the machine.** No secrets or keys, no message
or file contents, no prompt, no model output, no SDP. A user pastes a log into
an issue without reading it; assume this one will be. An id and a reason.

**Failures are not gated on `kDebugMode`, chatter is.** A release build has to
be able to say why it did not work, since that is the build a user is running
when they tell you it did not. Volume — a subprocess's output, a cache hit —
is `logDetail`, which is debug-only.

## Development

- Build/test Linux desktop inside the `flutter-dev` toolbox (host lacks
  cmake/ninja/clang++): `toolbox run --container flutter-dev flutter build linux --debug`.
- UI runs forwarded to host: `toolbox run --container flutter-dev flutter run -d linux --debug`.
- Voice mode on Linux needs `parecord` (`pulseaudio-utils`) or `pw-record`
  (`pipewire-utils`) on `PATH`; with neither, a session fails to start with a
  message saying so rather than hearing nothing.
- Package the Linux build:
  `tool/linux/make-appimage.sh build/linux/x64/release/bundle dist/entoli.AppImage`.
  Needs no toolbox; it downloads `appimagetool` itself.
- macOS builds on this host natively: `flutter build macos`, packaged by
  `tool/macos/make-dmg.sh build/macos/Build/Products/Release/Entoli.app dist/entoli.dmg`.
  See `macos/AGENTS.md` for the entitlements decision and what signing adds.
- Windows: nothing on this host builds or runs it. The `flutter build windows`
  and the MSI are `release-build.yml`'s windows job (`windows-latest`); test
  the chain by dispatching that workflow with no tag rather than waiting for
  one. See `windows/AGENTS.md`.
- Bundled tools (Android's proot and llama.cpp): `ANDROID_NDK_ROOT=$HOME/.android/ndk/<version>
  tool/android/build.sh arm64-v8a` then `tool/android/stage.sh`. None of it is run
  by the app build; without them an APK has no way to run a Linux and no model
  server. The llama.cpp half needs cmake and ninja, so the `flutter-dev`
  toolbox, and is built for arm64 alone. `$HOME` rather than `~`: a tilde is not
  expanded as an argument to `env` or inside quotes, and the build then fails on
  a literal `~`.
- iSH (iOS's emulator): `tool/ios/ish/build.sh`. The iSH source is a git
  submodule (shallow) at `tool/ios/ish/src/`; the build inits it and its
  `deps/` submodules, then compiles the core (libarchive included), the FFI
  bridge, and the guest's vdso into an XCFramework. Needs macOS, Xcode, and
  LLVM's clang/lld (brew install llvm lld) for the vdso. Not run by the app
  build; without it an iOS build has no shell to run commands in. `git
  submodule update --init
  --recursive` fetches the source — a clone without it has an empty `src/`.
- MLX for iOS and macOS: `tool/apple/mlx/build.sh`, which builds the
  `EntoliMLX` XCFramework both Runners link. Needs Xcode 27 and its Metal
  Toolchain component; not run by the app build, and without it neither
  Apple Runner links. See "The MLX models" in `ios/AGENTS.md`.
- The Linux model server: `tool/linux/build-llama.sh`, native (no toolbox —
  host cmake, ninja and glslc), sharing the pin in `tool/android/versions.sh`.
  Stages into `build/llama/`, which `linux/CMakeLists.txt` installs into the
  bundle when it is filled; a build that skipped it still builds and says what
  it is missing.
- git is no longer among them. The agent gets it from `apk` inside the Alpine
  rootfs, which is a distribution's job to patch rather than ours — so a device
  with no rootfs installed has no git.
- The NPU wants Qualcomm's SDK: `tool/android/setup.sh` fetches it into
  `tool/android/toolchains/` against a pinned SHA-256 and `build.sh` finds it
  there. CI runs it too, so what a release ships is what this builds. Only the
  NPU is gated on it: the build always carries the CPU and the Vulkan GPU
  backend, so a build without the SDK still accelerates most phones, and the
  settings page says the device has no accelerator only when it has neither an
  NPU nor a Vulkan-1.1 GPU — see "What the NPU actually is".
- Setup: `tool/prepare.sh` — packages plus codegen: build_runner, the
  embedded prompts, and Pigeon for the menu bar's protocol. The generated sources are
  not in the repository, so a fresh clone does not compile until it has run,
  and it wants running again whenever a `@freezed` or `@JsonSerializable` type
  changes. Every such type is in the core, so build_runner runs there:
  `dart run build_runner watch` from `packages/entoli_core/` is the answer
  while editing its `domain/`. CI runs the script through
  `.github/actions/flutter-setup`.
- The Flutter version is the one `.github/actions/flutter-setup` pins, and
  local work wants the same one: `pubspec.lock` is committed and CI runs
  `pub get --enforce-lockfile`, and `flutter_test` pins exact versions of
  packages like `collection` and `meta` per Flutter release, so a `pub get`
  on another Flutter rewrites the lock and CI refuses it. A dependency change
  is a `pubspec.yaml` edit plus the `pubspec.lock` it produces, in one commit.
- Analyze: `flutter analyze`. Tests: `flutter test` in `packages/entoli_app/`
  for the app (see its `test/AGENTS.md`), and at the root for what reads across
  the workspace: its structure, every package's translations, the tools and the
  iOS bridge.
- The repo is `dart format` clean at the default width, and CI fails a tracked
  file that is not: run `dart format` on what you change. The generated sources
  are not tracked and not checked.
- Every commit subject and PR title starts with one of `fix:`, `add:`,
  `remove:`, `refactor:` or `docs:` — e.g. `fix: keep a chat's draft on
  rename`. Pick the one that says what the change mostly is.

## Dependency note

Freezed 3.x requires `abstract class Foo with _$Foo` (not just `class`).
Build runner capped at `^2.15.1` to stay compatible with freezed 3.2.5's
analyzer constraint. riverpod_generator dropped due to analyzer conflict with
freezed; we use manual Riverpod providers.
