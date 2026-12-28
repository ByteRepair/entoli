# The Android half

## Staying alive off screen

Android kills a process nobody is looking at, and a turn is minutes of a model's
time and a half-written reply. `AgentService` is a `dataSync` foreground service
that says the process is busy; `TurnKeepAlive` starts and stops it from
`AgentBackend.runningTurns`, which is the chats `BuiltinBackend` has an agent
running for. It is a `ValueListenable` of ids rather than a count so that Stop
can abort each one, which is also why there is no `abortAll` — one way to stop a
turn.

**A turn's service also claims location, where it may.** Android gives an app
off screen its location only through a foreground service of the `location`
type, so a turn running with the app closed would otherwise find the Location
integration refused. `AgentService` adds the type on top of `dataSync` when the
location permission is held (`optionalServiceType`), and `ForegroundWork`
attaches without it when Android refuses, as it does for a trigger's wake,
which starts from the background. A permission granted mid-turn widens the
running service on the next `onResume`, which is where the system's dialog
returns to. There is no `ACCESS_BACKGROUND_LOCATION`: nothing reads the
location while no turn runs.

**A service per kind, not one for all.** `VoiceService` holds the microphone
while voice mode is listening and `DownloadService` holds a model being
fetched, and both are as much work the process must not be killed in the
middle of as a turn is. They are separate because a service has one foreground
notification and these are different things to stop — and because from
Android 14 the one that holds the microphone has to say so, hold
`RECORD_AUDIO`, and be started while the app is in use, none of which a
`dataSync` service may claim. Everything about *how* a service is held,
stopped, refused and woken is `ForegroundWork`; each one says only which it is
and what its notification reads. `BackgroundWork` therefore carries a kind
rather than a count, and `stopRequests` says which button was pressed —
killing every turn because a download was cancelled is not what the user
pressed. The wording stays in Kotlin for the first two; a download's cannot,
since which model is being fetched is the catalog's and Kotlin has never heard
of the catalog.

The newest is `SyncService`, and it is held for a different reason from the
others: nothing is mid-flight, but a WebRTC channel that no process running is a
channel no longer there. When the screen goes dark the process freezes, the data
channel dies, and a phone's end of a pair goes quiet for the night — this is
what stops that, behind the Sync page's "Keep connected off screen" setting (off
by default; the cost is a wake lock and a notification for as long as a device
is connected). `SyncKeepAlive` (`packages/entoli_app/lib/data/sync/`) reports
the connected peers to it and answers its Disconnect by calling the same
`hub.disconnect` the Sync page's row does — which is what drops the statuses and
releases the service, the notification going when the connections do rather than
when the button is pressed. The count is worded in Kotlin, the names ride in
from Dart the way a download's label does, and the action says Disconnect rather
than Stop — what it ends is connections, not work mid-flight.

`BackupService` holds a backup being written or restored, and is the one
with no button: cut off part-way, a backup is a broken file and a restore a
broken data directory, so there is nothing a Stop could safely do.

`SignInService` holds a CLI's sign-in while its page is open in a Custom
Tab: Android freezes a backgrounded process within seconds, and a frozen
proot leaves the program's `localhost` callback unanswered, the page
loading forever. `CliAccount` holds it from the program's start to its
exit, and its Stop cancels the sign-in.

**A swiped notification is put back.** Since Android 14 the user can dismiss
any foreground-service notification, and the service keeps running when it
goes — a swiped sync hold would look exactly like the failure it exists to
prevent, and the Disconnect would be gone with it. Nothing is told of a
dismissal, so `ForegroundWork` polls its own notifications (one array scan a
second, under the wake lock it already holds) and re-attaches the
notification through `startForeground`, silent because `setOnlyAlertOnce`
is on; a legitimate stop never meets the watch, since `stopService` runs
`onDestroy` and the watch dies there. `rePostOnSwipe` is the opt-in, sync the
only service that has; the others would want it eventually, which is issue
#244's.

**Nothing moves into the service.** The turn runs in the app's own isolate, as
it always did; all the service buys is the right for that isolate to keep
running. That is what keeps the invariant of "Carrying on an interrupted turn"
true: the UI that comes back is the one that never stopped listening, not a new
one reading a log. A second engine in the service would have broken it, and
would have had two copies of every session besides.

Two halves, and only together: the service stops the *process* being killed, and
a **cached `FlutterEngine`** stops the *isolate* dying with the activity when the
app is swiped off the recents list. `MainActivity.provideFlutterEngine` builds
one and puts it in `FlutterEngineCache`; `FlutterActivity` already declines to
destroy an engine the host provided, and the delegate runs the Dart entrypoint
only while Dart is not already executing, so a relaunch reattaches to the
running app rather than starting it again. `main` therefore does not run twice,
which is what makes the controllers, the sessions and the settings cache still
be there.

That is also why `onDestroy` throws the engine away again when the activity is
finishing and `ForegroundWork.busy` is false — which counts voice mode too,
since the session it holds is in that same isolate. Cached unconditionally it would be a
permanent change to what "a restart" means: `main` builds the `PromptLibrary`
once and the `Documents` cache reads each file once, and both are documented as
picking up an edit made behind the app's back on the next restart. With no eviction that
restart would only ever come when Android reclaimed the process, which is
nothing the user can do on purpose. So the sticky isolate lasts exactly as long
as the thing that needs it, and closing the app with nothing running gives a
genuinely fresh one next time.

An engine outliving its activity is also why every channel is registered on
the engine against the application context rather than in `MainActivity`: a
handler closing over the activity would hold a destroyed one for the life of
the process. `FilesChannel` starts everything it starts with
`FLAG_ACTIVITY_NEW_TASK`, which is what an application context needs.

Stopping is one path. The notification's Stop asks Dart, Dart aborts every
running turn, and the emptied `runningTurns` is what then stops the service — so
the notification goes when the work does rather than when the button is pressed.
What made that a second path rather than one was the *record*: `TurnEnd.aborted`
used to be set by `LocalChatHost.abort`, the caller, so a turn stopped from
anywhere else was logged as having finished. It rides on `DoneEvent.aborted`
now, which the backend sets wherever `abort` is reached, and the host still
sets it before awaiting because a backend that closed the stream without the
event would let `onDone` record the turn first.
`onTimeout` (Android 15 caps a `dataSync` service at six hours a day, and crashes
the app if it lingers) is the exception: it drops the service and leaves the turn
running, since the process is then merely killable again, which is where every
other platform already is.

`POST_NOTIFICATIONS` is asked for in `onCreate` rather than when a turn first
needs it. The service is started from a running turn, and by then there may be
no activity in front of the user to ask through — and a foreground service whose
notification cannot be shown is one the user can neither see nor stop.

The service is started while the app is in the foreground, never later: Android
forbids a backgrounded app from starting one at all. That is free here, because
a turn only ever starts from a tap. A refusal is caught all the same and stands
the service down, since an uncaught one in `onStartCommand` is a crash and the
daily cap can already have been spent.

`runningTurns` drops a chat *after* its event stream closes rather than when the
agent stops, which is the whole of what the seam is for: `Turn.finish` is still
draining the append queue and writing the `turnEnd` record when the loop ends,
and that is the window "When a turn is over" says the process must survive. What
is still not covered is the last few milliseconds of that write — the listener's
queue is the UI's, and the hold is released when the backend's stream closes, not
when the log falls quiet. A lease taken by the writer would close it, and would
be the thing to reach for if a killed tail ever shows up in practice.

Two costs are deliberate. The wake lock covers a turn parked on an approval
banner, where nothing is running and the phone is being kept from suspending for
as long as the user does not answer; releasing it there needs a second signal
through three layers for a rare case, and the six-hour cap bounds it. And the
notification's wording lives in Kotlin, because the port carries a count rather
than the chats — which is also what a notification naming the chat would have to
change. The sync hold is the same shape, minus the parking: it is behind a
setting, so the wake lock it holds is one the user chose.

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
