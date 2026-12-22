# The core

`packages/entoli_core/` is a chat without a platform: what a conversation is,
how it is kept, how a turn runs, and how it is drawn, for any front end to
run. The app is one front end and the share viewer the other; the core reaches
neither, no adapter, and no plugin. What a front end alone can do — a disk, a
microphone, a shell — the core asks for through an interface an adapter
implements and the front end binds at its root (the filesystem is handed to
`AppConfig`). The interface of every adapter lives here too, even ones only the
app binds (file picking, the share sheet, the menu bar), since an adapter
depends on the core and nothing else of Entoli's. It is a package because
Flutter bundles the assets of every package a build depends on, so a front end
has only what it chose.

`lib/` is five layers, each importing only those before it:

- **`model/`** — the terms: the conversation log, chats, projects, settings,
  the room a turn runs in, `AppConfig` and migrations, and the interfaces the
  rest is bound through.
- **`store/`** — the disk under them: `FileChatStore`, packing and unpacking a
  shared chat, the zip walk, skills on disk, sub-agents' logs.
- **`agent/`** — the turn: the loop, tools, approval gate, memory, and the
  model calls, over HTTP (`http.Client()`, so a browser's in a browser; the
  app runs under `http.runWithClient` with its TLS client). `Shell` in `model/`
  runs commands and `SandboxFolders` are the folders a sandbox grants; shells,
  sandboxes and CLI providers that run a program in the model's place stay
  with the platform that has processes.
- **`transcript/`** — what is drawn, as state: messages, activities, chapters,
  and the ports a host binds (`TranscriptHost`, the hand-offs, storage). No
  Flutter library but `foundation`.
- **`view/`** — the drawing: the conversation, widgets, the workspace explorer,
  theme and fonts. Fonts are package assets, so a family is named
  `packages/entoli_core/<family>` (`view/fonts.dart`).

No path exists in both core and app, so a path names one file. App, core,
adapters and viewer are one pub workspace with one `pubspec.lock`.
