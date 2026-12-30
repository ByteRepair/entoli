# Entoli

Flutter (Linux/Android/iOS/macOS/Windows) ChatGPT-style UI over a coding agent. Client-side:
it calls the user's own LLM endpoints and runs commands on their machine.

Everything the user sees is named Entoli: the data directory is
`~/.config/entoli` and the cache's leaf is `entoli`, overridden by
`ENTOLI_CONFIG` and `ENTOLI_CACHE`. Both were `agent-chat` until just before
the first release, renamed with no migration since nobody outside had data.
What still says `agent_chat` deliberately names a string nobody sees: the Dart
package, the method channels, the binary.

The application id, `io.byterepair.entoli`, is the Android `applicationId` and
`namespace` and the Linux `APPLICATION_ID` — one string. Changing it changes
the app's identity to Android, free only before a release; that is why the
Kotlin package moved with it.

## Where the rest of this is

Notes live beside the code they describe, loading when that code is read
instead of every session. A section named in a cross-reference is listed below.

- `packages/AGENTS.md` — The adapters, The two front ends
- `packages/entoli_core/AGENTS.md` — The core, its layers
- `packages/entoli_core/lib/model/AGENTS.md` — The conversation log, Starting a
  chat, and naming it, Skills and agents, Resending a message, Reactions,
  Attachments, Triggers, On-disk layout, Read-only directories, Migrations,
  Projects, The data store, The automatic update, Settings, Importing from
  other tools
- `packages/entoli_core/lib/model/settings/AGENTS.md` — The store, Origins and
  addresses, The declaration, Away, Merging
- `packages/entoli_core/lib/store/import/AGENTS.md` — Importing from other
  agent tools: each tool's on-disk layout and what is not imported
- `packages/entoli_core/lib/model/conversation-log.md` — The conversation log,
  Threads, Merging two logs, Resending a message
- `packages/entoli_core/lib/model/projection.md` — The projection, One
  accumulation, Compaction
- `packages/entoli_core/lib/model/goals.md` — Callbacks and the wired skill,
  Tracked work, Goals, Plans
- `packages/entoli_core/lib/model/resuming.md` — Carrying on an interrupted
  turn
- `packages/entoli_core/lib/model/starting-a-chat.md` — Starting a chat and
  naming it, Suggested replies
- `packages/entoli_core/lib/model/skills-and-agents.md` — Skills and agents,
  Tools per agent
- `packages/entoli_core/lib/model/reactions.md` — Reactions
- `packages/entoli_core/lib/model/attachments.md` — Attachments
- `packages/entoli_core/lib/model/triggers.md` — Triggers, The layers, The
  agent's own, Who a fire addresses, What a fire says
- `packages/entoli_core/lib/model/on-disk.md` — On-disk layout, Read-only
  directories, Migrations, Projects
- `packages/entoli_core/lib/model/data.md` — The store, A node, `DocumentNode`,
  `ChatLogNode`, What owns what
- `packages/entoli_core/lib/model/update.md` — The automatic update
- `packages/entoli_core/lib/model/sync/AGENTS.md` — Merging two logs
- `packages/entoli_core/lib/model/l10n/AGENTS.md` — The app's languages
- `packages/entoli_core/lib/model/bot_avatar/AGENTS.md` — Bot Avatars
- `packages/entoli_core/lib/model/room/AGENTS.md` — The room and its
  participants, The contract between direct and Omada chats, When a turn is
  over, Automatic retry rounds
- `packages/entoli_core/lib/agent/AGENTS.md` — The agent loop, Approvals,
  Running a command yourself, Hearing what was left running, Sub-agents,
  Sub-sessions, Untrusted text, Compaction, Attachments, Artifacts
- `packages/entoli_core/lib/agent/loop.md` — The agent loop in detail, Running a
  command yourself
- `packages/entoli_core/lib/agent/approvals.md` — Approvals in detail
- `packages/entoli_core/lib/agent/subagents.md` — Sub-agents in detail
- `packages/entoli_core/lib/agent/compaction.md` — Compaction in detail
- `packages/entoli_core/lib/agent/tools/AGENTS.md` — Tools, Background jobs,
  Questions, Web search, The browser, Images, Skills, The room's roster, The
  plan, The task list
- `packages/entoli_core/lib/agent/tools/browser.md` — The browser in detail
- `packages/entoli_core/lib/agent/tools/websearch.md` — Web search in detail
- `packages/entoli_core/lib/agent/tools/images.md` — Images in detail
- `packages/entoli_core/lib/agent/tools/skills.md` — Skills in detail
- `packages/entoli_core/lib/agent/memory/AGENTS.md` — Memory, The store, What
  reaches the turn, Workspace instructions, Gating
- `packages/entoli_core/lib/agent/connectors/AGENTS.md` — Connectors
- `packages/entoli_core/lib/agent/integrations/AGENTS.md` — Integrations
- `packages/entoli_core/lib/agent/mcp/AGENTS.md` — MCP servers
- `packages/entoli_core/lib/agent/llm/AGENTS.md` — Reaching a provider, A live
  conversation, Streaming transcription, How long a reply may be, How much of
  an allowance is spent, Errors, and how long the UI waits
- `packages/entoli_core/lib/transcript/AGENTS.md` — Activities on screen,
  Background jobs in the reply, Cards
- `packages/entoli_core/lib/view/chat/AGENTS.md` — Thinking and tool runs, A
  compact turn, and its divider, The plan, on screen
- `packages/entoli_core/lib/view/chat/widgets/AGENTS.md` — How a reply is set,
  Formulas, Code blocks, The scrolling list
- `packages/entoli_core/lib/view/chat/selection.md` — Selecting a reply, and
  copying it
- `packages/entoli_core/lib/view/widgets/AGENTS.md` — Shared UI (the core's),
  Notices, The side panel frame
- `packages/entoli_core/lib/view/workspace/AGENTS.md` — The workspace explorer
- `packages/entoli_app/AGENTS.md` — The app package
- `packages/entoli_app/lib/app/AGENTS.md` — The app layer's surfaces: View,
  Model, Model sources, Commands
- `packages/entoli_app/lib/app/chat/AGENTS.md` — A chat's model, sources and
  commands
- `packages/entoli_app/lib/app/settings/AGENTS.md` — Scopes over the store, The
  settings parts and their filters
- `packages/entoli_app/lib/core/platform/AGENTS.md` — Putting the update in
  place
- `packages/entoli_app/lib/ui/AGENTS.md` — Opening a link, Links into Entoli,
  The theme (Morning Edition), One control per look, What the settings page can
  change about it, The keyboard and the caret, The app's commands, The menu bar,
  The composer and the page bars
- `packages/entoli_app/lib/ui/sidebar/AGENTS.md` — The sidebar's list,
  Sub-sessions, Pinned chats, A chat's row menu, A chat's pull requests
- `packages/entoli_app/lib/ui/chat/AGENTS.md` — What the turn's extraction kept,
  A chat whose home device is elsewhere, The chats kept in memory, A shared
  chat, The chat page
- `packages/entoli_app/lib/ui/chat/widgets/AGENTS.md` — Replying to a passage, A
  command the user ran, The work, on screen, The task list on screen, What is
  running on screen, The agent's browser on screen
- `packages/entoli_app/lib/ui/settings/AGENTS.md` — How Settings is built,
  Disabled or hidden, Advanced settings, Setting overrides, Work folders,
  Project folder, The trigger editor, What the app is, Backing it all up
- `packages/entoli_app/lib/ui/settings/welcome.md` — The welcome tour and first
  run
- `packages/entoli_app/lib/ui/settings/providers.md` — Providers in settings
- `packages/entoli_app/lib/ui/settings/skills-agents.md` — Skills and Agents
  settings
- `packages/entoli_app/lib/ui/settings/categories.md` — The settings categories
- `packages/entoli_app/lib/ui/settings/backup.md` — Backing it all up
- `packages/entoli_app/lib/ui/widgets/AGENTS.md` — Shared UI, A catalog of
  things to download, The model catalog
- `packages/entoli_app/lib/ui/voice/AGENTS.md` — Reading one message out,
  Dictating into the composer, The dock, Touch to speak, Taking turns, How a
  session talks
- `packages/entoli_app/lib/ui/skills/AGENTS.md` — The skill page, New skill,
  the skill explorer
- `packages/entoli_app/lib/ui/share/AGENTS.md` — Sharing to Entoli
- `packages/entoli_app/lib/app/marketplace/AGENTS.md` — The marketplace page
- `packages/entoli_app/lib/data/sync/AGENTS.md` — The threat model, the
  handshake, the framing layer, two rendezvous transports, the peer connection,
  the SyncHub, mirroring a chat, keeping one offline, a paired device's
  project, meeting through iCloud, driving a turn from the other end, what the
  Sync page can do about a peer, secrets at rest
- `packages/entoli_app/lib/data/sync/mirroring.md` — Mirroring a chat
- `packages/entoli_app/lib/data/sync/turns.md` — Driving a turn from the other
  end
- `packages/entoli_app/lib/data/sync/connection.md` — Being dialled again, When
  something on the wire goes wrong
- `packages/entoli_app/lib/data/sync/lifecycle.md` — Keeping a connection
  through the screen going dark, The container's half of the hub
- `packages/entoli_app/lib/data/sync/devices.md` — What a device is called,
  What the Sync page can do about a peer
- `packages/entoli_app/lib/data/sync/pairing.md` — The pairing flows as pages
- `packages/entoli_app/lib/data/sync/settings.md` — Keeping the profile and
  providers in step, The settings documents
- `packages/entoli_app/lib/data/sync/storage.md` — Secrets at rest, Data dir
  layout
- `packages/entoli_app/lib/data/sync/cloud/AGENTS.md` — Meeting through iCloud
- `packages/entoli_app/lib/data/sync/signaling/AGENTS.md` — The relay, The LAN
  dialler, The pairing secret is not a valid base64 length
- `packages/entoli_app/lib/data/local/AGENTS.md` — The startup tools, Running a
  model on the device
- `packages/entoli_app/lib/data/local/models.md` — The engine, Loading one and
  when, How much context, What is in the catalog
- `packages/entoli_app/lib/data/local/native.md` — What the NPU actually is,
  Where it lives and what it costs
- `packages/entoli_app/lib/data/local/prompt-cache.md` — Prefilling the system
  prompt, Persisting the KV cache to disk
- `packages/entoli_app/lib/data/builtin/llm/AGENTS.md` — A program in the
  model's place (the CLI providers)
- `packages/entoli_app/test/AGENTS.md` — how the tests are written and what they
  fake
- `test/AGENTS.md` — the workspace tests
- `packages/entoli_share_viewer/AGENTS.md` — The shared-chat viewer
- `packages/entoli_voice/lib/AGENTS.md` — Voice mode, Live calls, What listens
  and what speaks, A provider's models, The system engines, Where the models
  live, Hearing and speaking
- `packages/entoli_voice/lib/system-engines.md` — The system engines in detail
- `packages/entoli_files/lib/AGENTS.md` — The choosers, The hand-offs, A
  backup's way out
- `packages/entoli_links/lib/AGENTS.md` — Opening links and receiving incoming
  ones
- `packages/entoli_share/lib/AGENTS.md` — The share sheet
- `packages/entoli_scanner/lib/AGENTS.md` — The camera that reads a pairing code
- `packages/entoli_webview/lib/AGENTS.md` — The in-app web view
- `packages/entoli_sync_transport/lib/AGENTS.md` — The WebRTC data channel sync
  runs over
- `packages/entoli_shell/lib/AGENTS.md` — Running the commands (the local
  shell), Bundled tools, A whole Linux under proot
- `packages/entoli_browser/lib/AGENTS.md` — The agent's browser
- `packages/entoli_integrations/lib/AGENTS.md` — The integrations' platform
  halves
- `packages/entoli_menu/lib/AGENTS.md` — The menu bar on macOS and iPadOS
- `packages/entoli_cloud/lib/AGENTS.md` — The user's iCloud
- `packages/entoli_media/lib/AGENTS.md` — Where the library is, The call
- `packages/entoli_paths/lib/AGENTS.md` — Where the app's data lives
- `android/AGENTS.md` — Staying alive off screen, The workspaces in the Files
  app, Being the assistant, Waking for a trigger, The app icon, The debug
  build's own
- `ios/AGENTS.md` — The icon, Export compliance, Privacy declarations, Why no
  host shell, The iSH driver, Bring-up status, The rootfs, Running off screen,
  The SwiftUI host, The menu bar, Voice mode, The workspace inside the guest,
  The workspaces in the Files app, Shortcuts
- `ios/Runner/AGENTS.md` — Export compliance, Privacy declarations, The Apple
  model, Triggers, Running off screen, The SwiftUI host
- `ios/Runner/entoli.icon/AGENTS.md` — the app icon's Icon Composer package,
  pointing at the macOS one
- `ios/WorkspaceProvider/AGENTS.md` — The workspaces in the Files app
- `ios/ish.md` — The iSH driver, Bring-up status, The interrupt, and its
  escalation, The rootfs
- `ios/guest.md` — The workspace inside the guest
- `ios/host-tools.md` — Tools the host runs
- `ios/mlx.md` — The MLX models, What a model holds between calls, The channel,
  The build
- `macos/AGENTS.md` — Why no sandbox, The entitlements, What a command runs on,
  The menu bar, The SwiftUI host, Shortcuts, Closing the window during a turn,
  What is absent and honestly so, Voice mode, The icon, The DMG, Self-update,
  Tests on this host
- `macos/Runner/AGENTS.md` — The entitlements, The SwiftUI host, Closing the
  window during a turn, Voice mode
- `macos/waking.md` — Waking for a trigger
- `macos/model-host.md` — The model host
- `macos/shortcuts.md` — Shortcuts
- `macos/dmg.md` — The DMG
- `macos/Runner/entoli.icon/AGENTS.md` — the app icon's Icon Composer package
- `windows/AGENTS.md` — The exe and its icon, The MSI, The sandbox helper,
  What is absent and honestly so, Self-update, and nothing Windows runs on
  this host
- `.github/workflows/AGENTS.md` — Releasing
- `tool/linux/AGENTS.md` — The Linux AppImage
- `tool/media/AGENTS.md` — Where the binaries come from, The shim, Building
  and testing, Licences
- `docs/AGENTS.md` — how the user-facing docs in `docs/` are written

## Architecture

One backend, `BuiltinBackend` — the built-in agent, in this process. No server,
no Python, nothing to install. `AgentBackend` stays as an interface so the UI
and repository can be tested against `FakeBackend`. The name *builtin* says
what the loop is not (mini-swe-agent's): see "The agent loop". `built-in` was
the contrast with a second, OpenCode backend; with one backend nothing
user-facing names it.

- `conv.jsonl` is the source of truth: a log, not a document. `ChatRoom`
  (`packages/entoli_core/lib/model/room/`, held by a `LocalChatHost` in
  `packages/entoli_app/lib/app/chat/`) appends a turn's events as they arrive; `ChatRepository` resolves
  the model and owns rewinding. Context is re-injected only when a turn is
  resent; otherwise the agent's own session carries it.
- The agent runs **on top of** Entoli: skills and agents are Entoli's,
  resolved where the message is composed and recorded on it, so the model reads
  the same words every time.

### Imports point one way

No `lib/` file reaches itself through its imports. Each core layer imports only
those before it; the app's `data/` imports nothing of `app/` or `ui/`, `app/`
nothing of `ui/`, and the core nothing of the app.
`test/core/import_graph_test.dart` fails on the first file that does. `app/` is
what the core `ui/` renders — the
chat controllers, each surface's model (state and actions), the app's actions
and destinations, the menu bar's layout — and imports no Flutter library but
`foundation`, so `ui/` owns how anything looks.

A cycle is a file that is both something others build on and a user of those
builders. Each place it could happen is held apart one of these ways:

- **A base apart from its catalogue.** `ToolActivity` is the base; every
  tool's list is `transcript/activities/catalog.dart`, above the tools.
- **State apart from a widget.** The open chat and project are
  `ui/selection.dart`: every page reads it, none owns it.
- **An interface where the concrete is above.** A tool's `Turn` holds
  `SubAgents`; the runner (the agent loop above the tools) implements it and
  the backend binds it.
- **A composite over an abstraction, bound at the root.** A reply is made of
  activities and a sub-agent's activity draws a reply; the reply depends on
  `ActivityCatalog`, which `main` binds like every port in `providers.dart`.
- **A route where two pages open each other.** Settings shows the welcome
  tour, which opens Settings by `settingsRoute`; `appRoute` builds the page.

## Saying what it did

**Anything the app catches and carries on from gets a line.** A failure caught
and dropped is indistinguishable from nothing having happened: sync shipped
with nine such places and "it will not pair" had nothing in any log or on
screen to go on.

**An error the user or the model sees says where it came from**: a provider's
by name and id, a connector's, a paired device's. The owner names it where its
errors leave it, never each message by hand; see "Errors, and how long the UI
waits" in `packages/entoli_core/lib/agent/llm/AGENTS.md`.

`logFailure` in `packages/entoli_core/lib/model/log.dart` is how: a `[tag]`
prefix naming the layer, one line with the reason and enough to say which thing
it was about. `debugPrint` is never called directly, so a log reads the same
however it is sent. `syncLog` wraps it for the nine call sites.

Three rules:

- **Failures, not traffic.** A log of everything is unreadable and nobody
  sends it. What earns a line is the arm nothing draws: a send that threw, a
  file that would not parse, a request nobody answered, a plugin that refused.
- **Nothing that should not leave the machine.** No secrets or keys, no
  message or file contents, no prompt, no model output, no SDP — assume a log
  pasted into an issue will be read. An id and a reason.
- **Failures are not gated on `kDebugMode`, chatter is.** A release build must
  say why it did not work. Volume (a subprocess's output, a cache hit) is
  `logDetail`, debug-only.

## Comments

A comment gives the reason the code is a specific way. Do not restate obvious
code, and keep what is left direct rather than verbose.

## Development

- Build/test Linux desktop inside the `flutter-dev` toolbox (host lacks
  cmake/ninja/clang++): `toolbox run --container flutter-dev flutter build linux --debug`.
- UI runs forwarded to host: `toolbox run --container flutter-dev flutter run -d linux --debug`.
- Voice mode on Linux needs a recorder on `PATH` — see "Hearing and speaking"
  in `packages/entoli_voice/lib/AGENTS.md`.
- Package the Linux build:
  `tool/linux/make-appimage.sh build/linux/x64/release/bundle dist/entoli.AppImage`.
  No toolbox needed; it downloads `appimagetool`.
- macOS builds on this host natively: `flutter build macos`, packaged by
  `tool/macos/make-dmg.sh build/macos/Build/Products/Release/Entoli.app dist/entoli.dmg`.
  See `macos/AGENTS.md` for the entitlements and signing.
- Windows: `windows/AGENTS.md` has the build and MSI; test the chain by
  dispatching `release-build.yml` with no tag.
- Bundled tools (Android's proot and llama.cpp):
  `ANDROID_NDK_ROOT=$HOME/.android/ndk/<version>`
  `tool/android/build.sh arm64-v8a`,
  then `tool/android/stage.sh`. None is run by the app build; without them an
  APK cannot run Linux or serve a model. The llama.cpp half needs cmake and
  ninja (the `flutter-dev` toolbox) and builds arm64 only. `$HOME`, not `~`: a
  tilde is not expanded by `env` or inside quotes, and the build fails on a
  literal `~`.
- iSH (iOS's emulator): `tool/ios/ish/build.sh`. It inits the submodule at
  `tool/ios/ish/src/` and its `deps/` submodules, then compiles the core
  (libarchive included), the FFI bridge and the guest's vdso into an
  XCFramework. Needs macOS and Xcode; see "Bring-up status" in `ios/AGENTS.md`
  for why the app build never runs it. `git submodule update --init --recursive`
  fetches the source — a clone without it has an empty `src/`.
- MLX for iOS and macOS: `tool/apple/mlx/build.sh`. See "The MLX models" in
  `ios/AGENTS.md`.
- The Linux model server: `tool/linux/build-llama.sh`, native (host cmake,
  ninja, glslc), pinned by `tool/android/versions.sh`. See "The Linux AppImage"
  in `tool/linux/AGENTS.md` for staging and install.
- git is no longer bundled — see "Bundled tools" in
  `packages/entoli_shell/lib/AGENTS.md`.
- The NPU needs Qualcomm's SDK: `tool/android/setup.sh` fetches it to
  `tool/android/toolchains/` against a pinned SHA-256 for `build.sh` and CI.
  Only the NPU is gated on it: the build always carries the CPU and Vulkan GPU
  backends, so a device without the SDK still accelerates most phones, and
  Settings reports no accelerator only with neither NPU nor Vulkan-1.1 — see
  "What the NPU actually is".
- Setup: `tool/prepare.sh` — packages plus codegen (build_runner, embedded
  prompts, Pigeon for the menu bar). Generated sources are not committed, so a
  fresh clone does not compile until it runs, and it wants running again
  whenever a `@freezed` or `@JsonSerializable` type changes. All are in the
  core, so build_runner runs there: `dart run build_runner watch` from
  `packages/entoli_core/` while editing its `domain/`. CI runs the script
  through `.github/actions/flutter-setup`.
- The Flutter version is the one `.github/actions/flutter-setup` pins; local
  work wants the same: `pubspec.lock` is committed and CI runs
  `pub get --enforce-lockfile`, and `flutter_test` pins exact versions of
  packages like `collection` and `meta` per Flutter release, so another
  Flutter's `pub get` rewrites the lock and CI refuses it. A dependency change
  is a `pubspec.yaml` edit plus the `pubspec.lock` it makes, one commit.
- Analyze: `flutter analyze`. Tests: `flutter test` in `packages/entoli_app/`
  for the app (see its `test/AGENTS.md`), and at the root for what reads across
  the workspace: its structure, translations, tools and iOS bridge.
- The repo is `dart format` clean at the default width; CI fails a tracked file
  that is not. Run `dart format` on what you change. Generated sources are not
  tracked or checked.
- Every commit subject and PR title starts with `fix:`, `add:`, `remove:`,
  `refactor:` or `docs:` — e.g. `fix: keep a chat's draft on rename`. Pick the
  one that says what the change mostly is.

## Dependency note

Freezed 3.x requires `abstract class Foo with _$Foo` (not just `class`).
Build runner capped at `^2.15.1` to stay compatible with freezed 3.2.5's
analyzer constraint. riverpod_generator dropped due to analyzer conflict with
freezed; we use manual Riverpod providers.
