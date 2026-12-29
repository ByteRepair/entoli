# Running off screen

How work keeps running with the app off screen: `WorkHold`, the
continued-processing task, its progress heartbeat, its stop and expiry, and why
MLX stops instead. See `AGENTS.md` for the Runner's other subjects and
`../AGENTS.md` for the iOS overview.

## Running off screen

iOS suspends an app seconds after it leaves the screen, and a turn is
minutes. `WorkHold` (`Runner/WorkHold.swift`) answers `agent_chat/background`
as Android's foreground services do: while a turn runs (`running`), a setup
installs (`settingUp`), a model downloads (`downloading`), a backup is written
or restored (`backingUp`), a CLI sign-in waits (`signingIn`) or a paired
device is connected with Keep connected off screen on (`syncing`), it holds a
`BGContinuedProcessingTask`, the one thing iOS lets user-started work keep
running on. One task for all of them, its subtitle naming each, since a
second task would be a second Live Activity. The prefill is not held: it is
MLX's, and off screen the GPU is refused. Nothing about the work moves; the
hold only buys the isolate the time.

**The task is submitted from the foreground or not at all.** A turn starts
from a tap, so that is free; a trigger's or a sync peer's turn that starts in
the background is refused and left as it was before, and so is a task the
system expired. Both are held again when the app next becomes active. It is
`.fail`, not queued: a queued task would say the work waits while it runs.

**A request that begins no task is made again**, every five seconds while the
app is in front and once more as it leaves. iOS refuses one under load, and
iOS 26's `submit` does not report every refusal.

**The task must report progress or it is expired as stalled**, and nothing
it holds knows its length: a turn, its sub-agents, a long command, a setup.
Dart already says exactly when work is held, so the progress is a native
heartbeat, a tick a second against a total kept a minute ahead, for as long as
the hold lasts. Not even a download's bar is real: its percent is reported
only as it moves, which on a slow link is minutes, so it is the subtitle's.
Counting the agent's steps was tried and left out what runs
longest between them (a command, a sub-agent, a setup).

**The system draws the task, and its stop is the only one.** iOS shows every
continued task as its own Live Activity with a stop button. The app does not
draw one of its own: a second activity next to it showed every turn twice. The
task's title and subtitle read as Android's notifications do ("Running 2
turns · Downloading Qwen3.5 4B (40%)"), worded in Swift since the port carries
counts and labels.

**The system's stop and its expiry are the same call.** Both run the task's
`expirationHandler`, and iOS does not say which one it was. Off screen, the
handler sends `stopRequested` for each held job that has a stop (turns,
download, sign-in, sync), the paths Android's buttons take, since the app is
suspended next and the work would be cut off anyway: a sync connection lasts
exactly as long as the activity. A backup has no stop and is left to finish.
In front, it drops the hold and leaves the work running, killable again, as
Android's `onTimeout` does; the jobs held then are not held again until the app
is next opened, or every progress report would bring the activity back, but a
job that starts later is.

The task asks for no GPU: background GPU wants the
`continued-processing.gpu` entitlement, so an MLX turn stops off screen:
`MlxChannel` cancels its generations as the app leaves, each ending in
`background` even if the app is back before it has unwound, and refuses a
reply, a load or a restore until it is back — a launch in the background
starts refused — rather than wait for the GPU to refuse the next command
buffer, which in a load ends the app. A remote provider's turn
is network and CPU, which the default covers. None of this answers on the
simulator as it does on a device; the recipe is a device: start a turn, lock
the phone, and watch it finish.
