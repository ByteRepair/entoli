# Widget tests and the fake clock

See `AGENTS.md` in this directory for the harness and the filesystem a test
runs on.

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
