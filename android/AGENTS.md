# The Android half

## Staying alive off screen

Android kills a process nobody is looking at, and a turn is minutes of a model's
time and a half-written reply. `AgentService` is a `dataSync` foreground service
that says the process is busy; `TurnKeepAlive` starts and stops it from
`AgentBackend.runningTurns`, which is the chats `BuiltinBackend` has an agent
running for. It is a `ValueListenable` of ids rather than a count so that Stop
can abort each one, which is also why there is no `abortAll` — one way to stop a
turn.

**Nothing moves into the service.** The turn runs in the app's own isolate, as
it always did; all the service buys is the right for that isolate to keep
running. That is what keeps the invariant of "Carrying on an interrupted turn"
true: the UI that comes back is the one that never stopped listening, not a new
one reading a log. A second engine in the service would have broken it, and
would have had two copies of every session besides.

See `staying-alive.md` — the services that hold the process, one per kind
(`AgentService`, `VoiceService`, `DownloadService`, `SyncService`,
`BackupService`, `SignInService`), the location type a turn's service claims,
the swipe watch, the one stop path and what the holds cost. Read it when
changing `ForegroundWork` or any service.

See `cached-engine.md` — the cached `FlutterEngine` that keeps the isolate past
the activity, its eviction and the channels registered against the application
context. Read it when changing `MainActivity`, `AppEngine` or a channel.

## The workspaces in the Files app

See `workspace-provider.md` — `WorkspaceProvider`, the tree the Files app and
every picker see, and the checks that keep the data directory out of reach.
Read it when changing the document provider or the tree it shows.

## Being the assistant

Picked as the system's assistant, Entoli is launched by the gesture that used to
raise Google's — long-press home, or a swipe up from a corner — and opens a new
chat, in the project and the view the Assistant settings name. Android's, and
only Android's.

The manifest half is an `ACTION_ASSIST` filter on `MainActivity`. `CATEGORY_DEFAULT` is
load-bearing rather than boilerplate — the role is offered to whatever
`queryIntentActivities(ACTION_ASSIST, MATCH_DEFAULT_ONLY)` finds exported, so
without it the app is not in the picker at all. Nothing else is needed: no
permission, and no `VoiceInteractionService`, which is the other way to hold the
role and is a great deal more than a launch signal.

**The launch is held rather than pushed**, which is the whole of what
`AssistantChannel` does. The gesture is usually what starts the app, and Dart is
not listening for a good while after that — so a launch waits in Kotlin until
`AssistantLaunch.take` asks, and the invoke behind `launched` is only a nudge
for an app that was already up. `FilesChannel` splits a share exactly this way,
and both halves are needed for the same reason, the cached engine included: an
activity whose engine was cached runs `onCreate` but not `main`, so the
first-frame read never repeats and the nudge is what carries that case.

`IncomingAssistant` wraps the app beside `IncomingShares` and is the same shape:
the postFrame read, the stream, and a flag so two gestures do not leave two
empty chats. It selects the project *before* it makes the chat, since
`startChat` and `startVoiceChat` both read `selectedProjectProvider` — which is
also what lets the view setting be nothing more than which of the two to call.
`AssistantView.voice` therefore inherits voice mode's own answer to missing
models: the settings prompt rather than a dead page.

A launch always makes a **new** chat. The gesture is how a conversation is
started, not how one is returned to, and the sidebar is still there for the
other thing.

The settings are app-level, with no per-chat override, for the reason the icon
and the theme are: the assistant is the app's, and the chat it opens does not
exist yet to have an opinion. Their category is drawn on every platform — the
settings are the app's whatever it is running on, and hiding them would make the
file's contents depend on where it was last opened. `assistantProject` is `null` for the default
project, which is the null `selectedProjectProvider` already uses.

**It holds a name, so it is a weak reference**, and that is answered in two
places rather than one because they answer different halves. `deleteProject`
clears it, beside the `selectProject(ref, null)` already there — the setting is
the other reference to a project that has just stopped existing, and left
written down it is written *back* by the next save, so recreating a project of
that name would silently re-arm it. And both ends read it through
`projectOrDefault`, since a directory can also go behind the app's back: the
field shows `Default` and the gesture lands there, rather than the field saying
one thing while the gesture recreated the directory. One function in
`model/project.dart` rather than the same test spelled twice, which is what it
was and which had already drifted — one end searched the list with the default
project in it and the other the list without.

## The app icon

See `app/AGENTS.md` — the cookie artwork, its adaptive layers, the `minSdk`
pin, the launch background and the debug build's own label and black vectors.
Read it when changing the icon, the launcher label or the debug build.

## Waking for a trigger

See `waking.md` — `reminders.json` to AlarmManager alarms, the receiver's cold
start, `ForegroundWork`'s alarm hold and the completion notification's tap.
Read it when changing reminder scheduling, the alarm receivers or `AppEngine`.
