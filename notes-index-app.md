# The notes index: the app, the adapters and the workspace tests

Notes live beside the code they describe, loading when that code is read
instead of every session. A section named in a cross-reference is listed below
with the note that holds it — here `packages/` other than the core, and the
workspace tests. The core's notes are in `notes-index-core.md`; the platforms,
the tools and the docs in `notes-index-platforms.md`.

- `packages/AGENTS.md` — The adapters, The two front ends
- `packages/entoli_app/AGENTS.md` — The app package
- `packages/entoli_app/lib/app/AGENTS.md` — The app layer's surfaces: View,
  Model, Model sources, Commands
- `packages/entoli_app/lib/app/chat/AGENTS.md` — A chat's model, sources and
  commands
- `packages/entoli_app/lib/app/settings/AGENTS.md` — Scopes over the store,
  Parts and filters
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
  chat, Find in the conversation, The chat page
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
- `packages/entoli_tutorial/lib/AGENTS.md` — The tutorial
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
- `packages/entoli_tinyasr/lib/AGENTS.md` — TinyASR's binding: the version check,
  finding the library, turns
- `packages/entoli_paths/lib/AGENTS.md` — Where the app's data lives
