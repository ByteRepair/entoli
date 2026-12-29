# The core

`packages/entoli_core/` is a chat without a platform: what a conversation is,
how it is kept, how a turn runs, and how it is drawn, for any front end to
run. It reaches no adapter, no plugin and neither front end (see "The
adapters" and "The two front ends" in `packages/AGENTS.md`). What a front end
alone can do — a disk, a microphone, a shell — the core asks for through an
interface an adapter implements and the front end binds at its root (the
filesystem is handed to `AppConfig`); every adapter's interface lives here,
even ones only the app binds (file picking, the share sheet, the menu bar). It
is a package because Flutter bundles the assets of every package a build
depends on, so a front end has only what it chose.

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
- **`view/`** — the drawing: the conversation, widgets, the workspace
  explorer, theme and fonts. Fonts are package assets, so a family is named
  `packages/entoli_core/<family>` (`view/fonts.dart`).

No path exists in both core and app, so a path names one file. App, core,
adapters and viewer are one pub workspace with one `pubspec.lock`.

## Dependency note

Freezed 3.x requires `abstract class Foo with _$Foo` (not just `class`).
Build runner capped at `^2.15.1` to stay compatible with freezed 3.2.5's
analyzer constraint. riverpod_generator dropped due to analyzer conflict with
freezed; we use manual Riverpod providers.
