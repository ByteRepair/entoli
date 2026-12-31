# The app layer's surfaces

A surface — the sidebar, a chat — is built from four parts, each depending on
the one above it:

- **View** (`packages/entoli_app/lib/ui/`): reads one model and calls the
  command object. It owns only what is not saved: scroll, focus, text
  controllers, drawers, dialogs.
- **Model**: one combined read model per surface, here in `app/`. It exposes an
  immutable snapshot and notifies when it changes. It holds no commands and does
  not touch Riverpod; it is given its sources and listens to them.
- **Model sources**: the truth outside the app layer — the repository, the
  room, the sync hub, the backend's running turns. They are passed into the
  model; each exposes a snapshot or changes, and the model listens to them
  itself. The model never reads a provider for them.
- **Commands**: the object that changes things, apart from the model
  (`TurnDriver`/`HostedChat` for a chat, `ChatEdits` and `ProjectEdits` for
  what the sidebar lists). The model never calls one.

The sidebar is `SidebarData` over five sources (`sidebar_sources.dart`). A
chat's read model is `ChatData` over its conversation and paired-device
sources, with the local host and the mirror driver as the commands; see
`chat/AGENTS.md`.

Settings has its models in `settings/AGENTS.md` — the scopes over the store
and the parts Settings is a tree of.
