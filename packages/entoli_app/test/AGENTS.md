# Tests

What the suite is built on, and the two or three things about it that are not
obvious from reading a test. The app's own notes are in
`packages/entoli_app/AGENTS.md`; the index is in the root `AGENTS.md`.

## Where the rest of this is

- `packages/entoli_app/test/data/AGENTS.md` — Downloading and the model stores,
  The CLI providers, The local runtime, Live sessions, Sub-agents
- `packages/entoli_app/test/data/sync/AGENTS.md` — What the wire is not tested
  against
- `packages/entoli_app/test/domain/AGENTS.md` — Turn keep-alive
- `packages/entoli_app/test/app/AGENTS.md` — Backing up and restarting
- `packages/entoli_app/test/ui/AGENTS.md` — Voice and the assistant gesture,
  The file handoff, The terminal page and the shell, Odds and ends
- `packages/entoli_app/test/live/AGENTS.md` — The live test

## What is shared

`packages/entoli_app/test/harness.dart` holds `TestApp` — the app over a
throwaway data directory with the backend faked — plus `tempConfig`,
`makeState`, the dropdown finders, and the pumping helpers below. `writeSkill`
writes a skill the library will actually offer: since skills are held to the
Agent Skills spec (see "Skills and agents" in
`packages/entoli_core/lib/model/AGENTS.md`), its `SKILL.md` carries a `name:`
matching the folder and a `description`, and its `metadata:` argument is the way
a test writes the client keys — `{"invocation": "callback"}` makes it one the
controller dispatches. `packages/entoli_app/test/fakes.dart` holds
`FakeBackend`, whose `scriptedEvents` and `hold` drive a turn, `push` sending a
held one its next event, beside
`FakeFilePicker`, `FakeBackgroundWork`, `FakeFileHandoff`, `FakeBackupHandoff`,
`FakeAppRestart`, `FakeVoice`, `FakeAssistantLaunch` and `testLibrary`.

`TestApp.retry` is the wait before a turn's automatic retry round: the real
backoff until a test sets `app.retry.wait`, to let a round go at once or hold
it on a completer.

The suite runs from the package's root, so a test reading a file the
repository holds outside the package (the bundled prompts) names it with
`repoPath` (`test/repo.dart`). A test about other packages' files or the root's
own belongs in the root's `test/` instead.

`FakeBackend.compact` is scripted with `scriptedSummary` (null is a
summarizer that said nothing) and recorded in `compactionCalls`;
`usageHolder` is what `usageFor` answers, the auto-compact threshold's input.
`providerUsageHolder` is what `providerUsage` answers per provider id, the
allowances the Providers section draws.

**A process belongs in a test where the process interaction is this repo's own
contract** — `LocalShell`'s kill and sessions, `tree_ops`'s `chmod` and `rm`,
the real `tar` whose execute bit is the point. Where a test would be standing in
for the process merely to say dart:io streams stdout and `kill` kills, the test
asserts the framework rather than the app and is left out: `LinuxRecorder`'s
stream-and-stop is pinned nowhere for that reason, and the first hand-run of
voice mode is where a break there would show. Everywhere else an external system
is faked, through a port the app already carries — a `Fake*` in
`packages/entoli_app/test/fakes.dart` where one exists — for the general rule:
**mock what crosses the app's seam, and never assert against time.** Where the
process stays real, its timing does not: a fixed `Future.delayed` aimed at the
gap between starting and being ready is a bet on the runner's load (a suite run
under `--concurrency 8` on a two-core machine is the load), and the wait is
event-driven instead — poll a thing the code already publishes
(`local_shell_test.dart`'s `printed` reads the run's live output) until it says
the moment being aimed at has arrived.

`app.secrets` is the `AppSecrets` the settings notifiers write into — the real
one over an in-memory `FakeSecretStore`, so what a page reads back after it
saves is the class's own behaviour rather than a fake's. Assert on
`app.secrets.providerKey(id)` rather than on `settings.json`, which no longer
carries the keys.

`heldTurn` is a chat parked mid-turn with one event delivered and the widget it
raises on screen, over a backend whose `hold` keeps the turn open the way a real
one is while it waits to be told something. Everything drawing turn-scoped view
state wants it — approvals and questions today — because the ten lines that get
a chat into that position are the same ten each time, and the second copy of
them was already drifting from the first.

`seedChat` is a chat that is actually in the sidebar, which `createChat` now
is — it writes as it creates, so this is that call and nothing else.
`writeChatTo`
(and `TestApp.writeChat`) is for one that has a conversation in it: there is no
whole-log write on `ChatStore` to reach for, since a log is only ever appended
to, so it writes the state and then appends `recordsOf` the messages — which is
what a turn would have done. It closes each reply with a `turnEnd` as well:
without one the chat reads as a turn the process was killed in the middle of and
is offered to be carried on, which is the point of `finished: false` and a
surprise everywhere else.

`TestApp.create(remotes: …, mirrors: …)` is a chat mirrored from a paired
device — the rows the sidebar's Remotes section draws, and what one of them
reads as when it is opened. Both are provider overrides rather than a faked
`SyncHub`, and the empty default is load-bearing: the sidebar and the chat page
both ask whether a chat is mirrored, and there is no hub in a test container to
ask. What the real controller derives from a live mirror is pinned in
`data/sync/sync_hub_pair_test.dart` instead, over two hubs on a loopback
`ByteChannel` — the only place the handshake, the framing and the resource
chunking actually run.

## The filesystem a test runs on

`tempConfig` is a real temp directory, torn down when the test ends;
`loadedTempConfig` is one `AppConfig.load` made from nothing, a first launch's
state, and `tempDir` an empty one for a file staged outside any data directory. That is what `TestApp` uses by default, and what the store and
repository tests assert against with `dart:io` — the layout on a disk is the
thing under test, so `File(config.stateFile(id)).existsSync()` is the honest way
to check it.

`FakeChatStore` is for the other kind: a test whose subject is *what* was
written rather than where it landed. `TestApp.create(store: …)` takes one, and
its `records(id)` hands back the chat's log directly. The log tests use it
because reading records back off a disk meant polling for them, and a poll
under a parallel test run is a test that flakes — twice, before they moved.
Reach for it when a filesystem is incidental to what is being checked, not to
avoid the pumping below.

`memoryConfig` is the same answer for the documents: a data directory on a
`MemoryFileSystem`, handed to `TestApp.create(config: …)`, for a test whose
subject is what a setting became. A save a listener starts is awaited by
nobody, and on a temp directory it can land after teardown has deleted it.

A test that writes `settings.json` has to go through `config.documents.write`,
not the file: the app reads settings from the synchronous copy `Documents`
holds, and a file written behind it is not seen. `seedSettings` is that write,
and is deliberately not awaited: the copy is updated on its first line, so a
load on the next one already sees it, and awaiting real file I/O from a
`testWidgets` body hangs on the fake clock.

## Widget tests and the fake clock

`TestApp.pump` turns `DecorativeMotion` off: a live Bot Avatar and the
thinking slider's field move for as long as they are on screen, and a page
that never comes to rest is one `settleIo` spins on until its real-time limit
and `pumpAndSettle` times out on. A widget's own test pumps it with motion on
and waits on what it does — a pick lands on the tap — rather than on rest.

A `testWidgets` body runs on a fake clock, and real file I/O only advances
inside `runAsync`. Since the store became asynchronous, awaiting it directly in
a widget test waits forever rather than failing — so anything that reads or
writes through the store or the settings goes through `io(tester, …)`.

`settleIo` is `pumpAndSettle` with real rounds interleaved. Two reasons it
exists rather than the plain call: anything reading the store draws a spinner
until it answers and a spinner is a running animation, so settling on one times
out; and a write started by a tap shows no spinner at all while it runs, so an
idle frame is not evidence that it landed. It asks the disk instead:
`tempConfig`'s filesystem is a `TrackedDisk` (`test/tracked_disk.dart`), which
counts what it has not answered. `least` is a floor of real rounds for work the
disk does not see, an image decoding or a hash.

`pumpUntil` is the same idea aimed at a finder, for waiting on something to
appear, and `settleUntil` at a condition. Both fail where it never comes.

In a `test`, `TrackedDisk.atRest()` is when everything asked of the disk has
been answered and led to no more, which is how to assert that something did
*not* happen. A room is idle only then: between two members' turns nothing runs
(`waitIdle` in `chat_controller_test.dart`). `tempConfig` waits for it before
deleting the directory, so what a test leaves running cannot fail after it.

`ENTOLI_SLOW_DISK=25 flutter test` holds every answer back 25 ms. A test that
guesses how long the disk takes then fails every time rather than on a loaded
runner alone, so run a new one that way.

`io` is for work that starts inside it; a future the test already holds is
`settleOn`'s, which says why.

`pressBack` is Android's back key, and on its own it proves nothing: it goes
through `handlePopRoute`, straight to the framework, and a real press is only
forwarded while the framework has claimed the key. Whether the app *would*
answer one says nothing about whether it would ever get one — see "The chat
page" in `packages/entoli_app/lib/ui/chat/AGENTS.md` for what that costs.

`frameworkHandlesBack` is the other half, so assert it beside any `pressBack`.
It records what the app sent to `SystemNavigator.setFrameworkHandlesBack`,
newest last, and it has to be installed before the action. Two things it does
that a reader would not expect: it resumes the app, since `WidgetsApp` says
nothing to the engine until there is a lifecycle state and a test starts with
none, and it takes over `SystemChannels.platform` for the test — which is also
`Clipboard`'s and `HapticFeedback`'s, so anything asserting on those cannot use
it as it stands.

Do not reach for the memory filesystem to avoid all this. It was tried: sembast
resolves through timers, not microtasks, so a widget test hangs on it exactly as
it hangs on a disk. `runAsync` is the only answer.
