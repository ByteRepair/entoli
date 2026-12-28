# Widget and UI tests

What the app's widget tests and settings pages share. The harness, the
filesystem rules and the fake clock's own section are in
`packages/entoli_app/test/AGENTS.md`.

## Voice and the assistant gesture

`FakeAssistantLaunch` is the assistant gesture, and its two halves are the two
routes a launch takes: `pending` is one Kotlin noticed before Dart was
listening, which is the gesture that started the app, and `launch()` is one
arriving while it is already up. A launch into voice mode wants
`pump(settle: false)` and `pumpUntil`, since a starting voiceprint never comes
to rest.

`FakeVoice` is voice mode with neither a microphone nor a model: `hear` is the
user saying something and `spoken` is what the reply came out as, which is the
pair every voice test is written against. `TestApp.create(voiceModels: …)` is
what is downloaded, and the default is nothing — which is what takes the voice button
off the composer. `voiceModelIds` is the pair to install and `voiceModelPair`
the same two with their halves named, so that installing one id and picking
another — which leaves voice mode reading "not ready" and every assertion under
it taking the settings branch rather than failing — is not something a test can
do by hand. `TestApp.pickVoiceModels` picks them, and wants a real clock:
`io(tester, app.pickVoiceModels)`.

A voice session is the seat's: `voice_test.dart` opens one through
`voiceSeatProvider`, whose `open` completes once the session is on or has said
why it is not, and ends it with `close`.

**The turn-level voice tests are `test`, not `testWidgets`**, for the reason
`chat_controller_test.dart` is: a turn is driven by real futures, and
`testWidgets` runs inside a fake clock where a bare `Future.delayed` only
completes when the tree is pumped. Anything asserting on what a spoken turn
wrote belongs beside them; anything asserting on what is drawn is a widget test
over `FakeVoice` with nothing running.

## The file handoff

`FakeFileHandoff` is which platform the workspace explorer thinks it is on, and
its two named constructors are the two answers — `desktop()` has a file
manager and nothing else, `android()` has the share sheet both ways.
`TestApp.create(handoff: …)` takes one. The explorer draws a different toolbar
for each, so the platform is the fixture rather than something to guess at
with `defaultTargetPlatform`.

## The terminal page and the shell

`TestApp.create(linuxHost: …, linuxes: …)` is the two halves the Terminal page
turns on — how this device would run a Linux (a `LinuxHost`), and which are
installed — with
`FakeRootfsStore` behind them. Its `installing` completer holds a download open
so a test can see the row mid-flight. What a command actually runs under is not
faked either: `entoli_shell`'s `local_shell_test.dart` builds a `ShellDriver`
out of `/usr/bin/env`, which really runs, and its `proot_test.dart` pins the guest driver's
invocation itself as a pure function — between them they are what can be checked
about proot on a machine with no Android on it. The shell's own contract is
checked the same way: its tests run real commands through the host's real
shell, so a `cd` or an `export` that does not stick, or a stop that does not
leave the chat where it stood, is a test failure rather than a discovery.

## Odds and ends

`ModelPicker` is tested directly in `model_picker_test.dart` rather than through
both settings pages, since it owns every rule about the provider/model pair and
they only say where the values come from.

`openCategory` is the settings page's sidebar. A test window is narrower than
`navBreakpoint`, so a category there is drawn in front of the list rather than
beside it — the helper goes back first when the bar is not the list's,
which is what lets the same call work at either size. Every category needs it
now, General included: narrow, the page opens on the list and nothing else.
`pumpSettings` is that plus the pump, and it takes the category rather than
defaulting to one: the two settings test files wanted opposite defaults, which
made the same call mean different pages depending on which file was being read.

`useWindow` is a window size for the length of a test, reset when it ends. Any
test either side of `navBreakpoint` needs one, and a copy that forgets the reset
breaks a *later* test rather than itself.

`TestApp.pump` supplies the `MaterialApp` itself, so nothing pumped through it
can say anything about the app's own theme. `theme_test.dart` pumps
`AgentChatApp` directly for that, and is the only place the real one is built.
Its `brightness` is for the few widgets that pick a colour per palette instead
of reading one out of the scheme — a code block's token colours are the only
ones so far, and they are wrong in exactly one direction, so both are asserted.

`enabled` is whether an icon button would do anything, over `buttonTipped` where
one is named by its tooltip. A dead button is still drawn and still hit by a
tap, so a test that presses it and asserts nothing happened cannot tell disabled
from broken — the callback is the only witness there is.

A reply still being written ends in a caret, and a caret is a `WidgetSpan`, so
its placeholder is part of what that span reads as: `find.text` will not match
the words even with `findRichText`, and those tests use `find.textContaining`.

`clipboard` collects what the app copied. It takes `SystemChannels.platform`
over for the test the same way `frameworkHandlesBack` does, so a test wanting
both wants one of them — which is why neither is written out per file.

`link_opener_test.dart` hands the opener a fake `WebView` that loads nothing
and keeps the page's `onNavigated`, which the test fires by hand. What the
plugin's view does with a navigation is `entoli_webview`'s own test, which
fakes `webview_flutter` at its platform interface. The fake stays in the one
file that wants it. Its `androidTest` sets `debugDefaultTargetPlatformOverride`,
since the in-app web view is Android's alone, and undoes it inside the body:
flutter_test checks that variable before a tear-down runs.

The composer's keyboard is asserted as `tester.testTextInput.isVisible` rather
than as which node holds focus. The rule the composer keeps is about the
keyboard, and the field has no `FocusNode` to reach for anyway.

Where the caret is the subject rather than the keyboard, `holdsCaret` asks the
`EditableText` inside the field — which is also what a `SelectableText` is built
out of, so a reply answers the same call. `softKeyboard` is the keyboard itself:
the view insets, which are all the platform ever says about one. `TestApp.pump`
wraps what it pumps in `FocusFollowsKeyboard` because `main` does, so a page under
test answers a keyboard closing the way the app would.
