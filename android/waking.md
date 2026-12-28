# Waking for a trigger

How Android wakes a dead process for a reminder through AlarmManager, holds
it through the turn and deep-links the completion notification. See
`AGENTS.md` for the Android overview.

## Waking for a trigger

A trigger set while the app was closed fires through AlarmManager, and the
process may have been dead since it was set. Schedules and timers ride this;
a file trigger has nothing here to hand to — it fires while the process runs,
which is what a watcher is. `ReminderReceiver` is the entry
point: it stashes the trigger id in `RemindersChannel`'s held-pending list
(the same shape `AssistantChannel` has for the assistant gesture), starts
`AgentService` synchronously inside the alarm's temporary allowlist window, and
calls `AppEngine.runIfIdle` to cold-start the Flutter isolate if nothing was
running.

**The alarm carries only its request code**, as an extra beside the
PendingIntent's own (which the receiver never sees; extras are not part of a
PendingIntent's identity, so cancel still matches). The receiver maps it to the
trigger id through `reminders.json`, the list the boot receiver reads, so Dart
is handed ids and nothing on its side knows codes reach the receiver at all. A
code no record holds is a trigger deleted since it was armed, and is dropped.

**The service starts in Kotlin, not Dart.** `TurnKeepAlive`'s
`BackgroundWork.running(1)` goes through a MethodChannel round trip that may
fall outside the allowlist window; starting `AgentService` directly in the
receiver is what lets the turn run at all. A refusal is caught — an uncaught one
in a broadcast receiver is a crash — and the turn then runs merely killable,
which is where every other platform already is.

**What the receiver started counts as a hold.** `ForegroundWork.holdForAlarm`
is that bookkeeping, and `busy` reads it with the rest: without it the statics
say the process is idle while a reminder is being woken for, and the first
`hold(false)` from anything else — a download finishing, a prefill clearing —
takes `AppEngine.releaseIfUnwanted` at its word and destroys the engine under a
turn that has not registered itself yet. Dart releases it through `doneFiring`
once the scheduler has dealt with the fires, which is also what stops a wake
with nothing to run from holding the process open for good.

**A turn nobody can hold is not started.** The scheduler's own timer fires on
time whether or not anyone is looking, and a backgrounded app may not start a
foreground service at all — so off screen that timer was starting turns nothing
kept alive, and the system killed the process partway through the reply. It now
asks `canHoldTurn` first (`ForegroundWork.busy`, or this process being in the
foreground) and, where the answer is no, hands the fire back to AlarmManager for
the time it was already due. The broadcast comes back within seconds, the
receiver takes the hold inside its window, and the same fire runs held. Once per
reminder: a second refusal means the broadcast is not getting a hold either — a
device with exact alarms denied — and by then running it killable beats not
running it.

**`AppEngine` is the one place the engine is built.** Every way the process
comes to be running Dart goes through `AppEngine.ensure` — an activity launch,
or an alarm waking nothing — so channels and `GeneratedPluginRegistrant` are
registered exactly once and both paths get an identical engine.
`MainActivity.provideFlutterEngine` delegates to it; `configureFlutterEngine`
is a no-op because plugin registration moved into `ensure`, where the default
would otherwise register them a second time. `runIfIdle` executes the Dart
entrypoint headlessly (runApp builds the widget tree with no surface; frames
begin when an activity eventually attaches), guarded by `isExecutingDart` so
`main` never runs twice.

**A cold-started engine is released when its work drains.** `AppEngine.everAttached`
tracks whether an activity ever came up; `ForegroundWork.hold`, when the last
piece of work ends and `!everAttached && !busy`, calls `AppEngine.releaseIfUnwanted`
to destroy the cached engine. Without this, a sticky isolate nobody opened is a
restart that never comes — `main` would not re-run, so a settings file or prompt
edited behind its back would go on being ignored. An engine an activity did
attach to belongs to `MainActivity.onDestroy`'s rules instead. Both end in
`AppEngine.release`, which resets `everAttached` — the process outlives the
engine — and first SIGKILLs this process's direct children (found by ppid in
`/proc`): what Dart started with `Process.start`, a llama-server or a
command that is running, survives the isolate, and nothing else on Android stops it.

**The boot receiver re-arms from `reminders.json`**, reading `nextFireAt` (the
epoch millis Dart precomputed) rather than doing recurrence math of its own —
a second copy of that math in Kotlin would drift across DST and month ends.
`TIME_SET` and `TIMEZONE_CHANGED` trigger the same resync. The file is read
through `appDataDir` (`DataDir.kt`), the one path `WorkspaceProvider` uses too
with no engine running.

**`POST_NOTIFICATIONS` cannot be requested from a receiver**, which is why the
Reminders settings page asks for it when the first reminder is scheduled — an
activity is present there. A device where the app was never opened post-install
gets no notifications from a cold-started reminder; the service still runs, the
turn still completes, and the chat is on disk for the next open.

**The completion notification's tap deep-links to the chat.** `RemindersChannel`
builds an explicit `Intent` carrying the chat id to `MainActivity`;
`MainActivity.onCreate` and `onNewIntent` hand it to `RemindersChannel.receive`,
which stashes it held-pending and nudges Dart. `IncomingTriggerOpen`
(`packages/entoli_app/lib/ui/triggers/incoming_open.dart`) drains it on the
first frame and on each nudge, validates the chat still exists (a temporary
reminder chat can have been swept), and calls `openChat`.

**A turn failure posts on the same port, its own channel.** `RemindersChannel`
posts whatever its `channel` argument names — `reminders` for the reminder
completions, `turns` for a turn that gave up on its retries with nobody
watching (see `packages/entoli_core/lib/model/room/AGENTS.md`, "Automatic retry
rounds"). One port and one tap route, two channels, so silencing one half of the
app's bad news is a channel toggle rather than the feature's off switch.
