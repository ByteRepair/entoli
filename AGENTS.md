# Entoli

Flutter (Linux/Android/iOS/macOS/Windows) ChatGPT-style UI over a coding agent. Client-side:
it calls the user's own LLM endpoints and runs commands on their machine.

Everything the user sees is named Entoli: the data directory is
`~/.config/entoli` and the cache's leaf is `entoli`, overridden by
`ENTOLI_CONFIG` and `ENTOLI_CACHE`. Both were `agent-chat` until just before
the first release, renamed with no migration since nobody outside had data.
What still says `agent_chat` deliberately names a string nobody sees: the Dart
package, the method channels, the binary. The app's id, `io.byterepair.entoli`,
is in `packages/entoli_app/AGENTS.md`.

## Where the rest of this is

Notes live beside the code they describe, loading when that code is read
instead of every session. A section named in a cross-reference is listed in
the index, split by area:

- `notes-index-core.md` — the notes under `packages/entoli_core/`
- `notes-index-app.md` — `packages/entoli_app/`, the adapter packages beside
  it and the workspace tests
- `notes-index-platforms.md` — `android/`, `ios/`, `macos/`, `windows/`,
  `.github/`, `tool/` and `docs/`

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
prefix naming the layer — `sync`, `llm`, `import` and the rest — one line with
the reason and enough to say which thing it was about. Voice mode has its own
pair beside it, `voiceFailed` and `voiceLog` in
`packages/entoli_core/lib/model/voice.dart`, tagged `voice:` and never carrying
a transcript. Nothing calls `debugPrint` directly but those, so a log reads the
same however it is sent.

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

- Setup: `tool/prepare.sh` — packages plus codegen (build_runner, embedded
  prompts, Pigeon's contracts for the menu bar, iCloud, sign-in and the
  integrations). Generated sources are not committed, so a fresh clone does not
  compile until it runs, and it wants running again whenever a `@freezed` or
  `@JsonSerializable` type changes. All are in the core, so build_runner runs
  there: `dart run build_runner watch` from `packages/entoli_core/` while
  editing its `model/`. CI runs the script through
  `.github/actions/flutter-setup`.
- The Flutter version is the one `.github/actions/flutter-setup` pins; local
  work wants the same: `pubspec.lock` is committed and CI runs
  `pub get --enforce-lockfile`, and `flutter_test` pins exact versions of
  packages like `collection` and `meta` per Flutter release, so another
  Flutter's `pub get` rewrites the lock and CI refuses it. A dependency change
  is a `pubspec.yaml` edit plus the `pubspec.lock` it makes, one commit.
- Each platform and tool builds where its notes are: Linux (the `flutter-dev`
  toolbox, the AppImage, the model server, a recorder for voice mode) in
  `tool/linux/AGENTS.md`; macOS in `macos/AGENTS.md`; Windows in
  `windows/AGENTS.md`; Android's bundled tools and NPU SDK in
  `tool/android/AGENTS.md`; iSH and MLX in `ios/AGENTS.md`.
- git is no longer bundled — see "Bundled tools" in
  `packages/entoli_shell/lib/AGENTS.md`.
- Analyze: `flutter analyze`. Tests: `flutter test` in `packages/entoli_app/`
  for the app (see its `test/AGENTS.md`), and at the root for what reads across
  the workspace: its structure, translations, tools and iOS bridge.
- The repo is `dart format` clean at the default width; CI fails a tracked file
  that is not. Run `dart format` on what you change. Generated sources are not
  tracked or checked.
- Every commit subject and PR title starts with `fix:`, `add:`, `remove:`,
  `refactor:` or `docs:` — e.g. `fix: keep a chat's draft on rename`. Pick the
  one that says what the change mostly is.
