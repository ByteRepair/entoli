# Staying alive off screen

The foreground services that hold the process while work is in flight — one per
kind, how each is refused, stopped and put back, and what each costs.
`AgentService` is a turn's; the rest are here beside it. See `AGENTS.md` for
the Android overview and for the invariant that nothing moves into the service,
and `cached-engine.md` for the cached `FlutterEngine`.

## Staying alive off screen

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
loading forever. `ProviderAccount` holds it from the program's start to its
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
