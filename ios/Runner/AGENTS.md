# The iOS Runner

The Runner's Swift code and configuration: export compliance, privacy, Apple's
system model, triggers, background execution and the SwiftUI entry point. See
`../AGENTS.md` for the iOS overview.

## Export compliance

The app is in the middle row of Apple's table: **industry-standard algorithms
not provided by the OS**. Sync's own layer is libsodium (XChaCha20-Poly1305
secretstream, X25519 and Ed25519), WebRTC brings its own DTLS and
SRTP, and Dart's HTTPS is the engine's BoringSSL rather than `URLSession`. None
of it is proprietary, so there is no CCATS; the one document that row asks for
is a **French encryption declaration** (ANSSI), and only for distribution on
the App Store in France.

So `ITSAppUsesNonExemptEncryption` is `false` in `Runner/Info.plist` **on the
condition that France is excluded from the app's availability** in App Store
Connect; with France out there is no documentation to provide, and the key is
what stops App Store Connect asking on every upload. Adding France means filing
the ANSSI declaration first, uploading it under App Information → App
Encryption Documentation, and then setting the key `true` beside the
`ITSEncryptionExportComplianceCode` Apple issues on approval. The note lives
here rather than as a comment beside the key because Xcode rewrites
`Info.plist` without its comments.

## iCloud

`Runner.entitlements` names the CloudKit container and push that iCloud Sync
runs on (see `packages/entoli_cloud/lib/AGENTS.md`), and `Info.plist` the
background mode that lets a push wake the app. The App ID has to have iCloud,
with the container `iCloud.io.byterepair.entoli`, and Push Notifications, or
an export is refused; the container's schema has to be deployed to production
in CloudKit Console, or a release can read no note.

## Privacy declarations

App Store processing reads the binary, not the UI, so a key is owed for
whatever is linked, offered or not. `NSCameraUsageDescription` is the
prompt the pairing scanner and the composer's Camera raise, one string for
both, and would be owed even without them, since
`mobile_scanner` and WebRTC link `AVCaptureDevice`; an upload without it is
refused. `NSPhotoLibraryUsageDescription` is owed the same way, for
`image_picker`, though the composer's Image never raises it: PHPicker asked
without full metadata hands over only what was picked, with no prompt.
`NSLocalNetworkUsageDescription` is the wording of the prompt the first
local-network connection raises: the same-LAN pairing (`SignalingServer`
listens on `0.0.0.0` here too), sync over the LAN after it, or a provider the
user runs on their own network (an Ollama or LM Studio at a LAN address).
`NSLocationWhenInUseUsageDescription` is the prompt the Location integration
raises when the user switches it on (Settings > Integrations), and only then;
CoreLocation is `entoli_integrations`' and is not a required-reason API.
The other integrations' strings are the same kind, each raised only when its
switch is turned on: `NSCalendarsFullAccessUsageDescription` and
`NSRemindersFullAccessUsageDescription` for the calendar and its tasks,
`NSAlarmKitUsageDescription` for the clock, `NSAppleMusicUsageDescription` for
the music library, `NSHealthShareUsageDescription` and
`NSHealthUpdateUsageDescription` for Health, which also wants the
`com.apple.developer.healthkit` entitlement in `Runner.entitlements` (the App
ID needs the capability too). Mail and Messages are compose sheets and ask
nothing.

`Runner/PrivacyInfo.xcprivacy` declares the required-reason APIs the Runner
binary itself calls — the force-loaded iSH core above all — which the plugins'
and frameworks' own manifests do not cover: `stat`/`fstat`/`lstat`/`fstatat`
as file timestamps (C617.1, inside the container), `fstatfs`/`fstatvfs` as
disk space (85F4.1, the guest's `df`), and `mach_absolute_time` as boot time
(35F9.1, elapsed time). Its tracking and collected-data entries are empty
because `PRIVACY.md` says so, and they follow it rather than this file. A new native library or plugin wants its
undefined symbols checked against Apple's list (`nm -u` on the built
binary) and a reason added here for any new category. `sodium` (libsodium by
native assets) was checked this way: it adds `fstat`, already covered by
C617.1, and otherwise only libc memory, locking and randomness calls.

## The Apple model

`AppleFmChannel.swift` answers the `agent_chat/apple_fm` channel — `AppleFm` and
its client are the Dart half, in
`packages/entoli_app/lib/data/local/apple_fm.dart`. The model is the OS's own
`SystemLanguageModel`, composed as an ordinary provider beside the llama pool in
`modelProvidersProvider` (`appleProviderId`, an endpoint carrying its own
client), so the registry, the pickers and a chat's pinned model see a provider
like any other. No server: iOS has no exec, and the framework *is* the model —
the llama pool this build never carried is not a gap here, for once; this entry
is.

**It names chats and does nothing else.** The 8,192-token window is mostly
the agent's own prompt and tools — about 6k before the first message — so a
turn on it opens with a compaction every time, which is a chat that works in
name only. `isTitleOnlyModel`
(`packages/entoli_core/lib/model/local_model.dart`) is the one gate: the
backend resolves it for the title's ask alone and refuses a turn on it with a
line saying so, only the Title LLM picker (`ModelRole.title`) lists it, and the
welcome tour does not count it as a model connected — so an iOS device sets up a
provider before its first chat, or downloads an MLX model (see `../mlx.md`). Lifting it is
the predicate and nothing else, once a slimmer prompt fits the window.

Three decisions worth knowing before touching it:

- **A tool call is reported and ended, not run.** `BridgeTool` forwards the
  decoded arguments over the channel and throws, and the generation is
  cancelled at the report: the agent in Dart owns the loop, because
  approvals, the recorder and the projections hang off that ownership. What
  the framework would have done with the report — feed it back to the model
  and carry on — is what the cancellation stops; that a thrown tool error
  also ends a `.allowed` generation is the hand-run's to confirm.
- **The history is seeded as text** — prompt and response entries, tool
  calls worded inline — a fresh `LanguageModelSession` per call, nothing
  held between asks. That is the parity the projection enforces for every
  other provider; what it hands over is Apple's own KV reuse, unmissed at
  the 3B-model scale this is for.
- **The context window is the model registry's constant**
  (`contextWindowOf`, 8,192), not a handshake field: the compaction budget
  and the auto-compact threshold both read it there, and the app-wide
  `totalContext` guess is what everything else answers. Where the session
  reports its own counts (iOS 27 and later) they ride the done frame, and
  those are the threshold's real numbers.

The availability is asked once at launch (`platformCreateAppleFm`). The
endpoint exists where the OS *could* run the model — so a device where
Apple Intelligence is off, or its assets still fetching, sees the model and
reads the wording at first turn — and does not exist where the hardware
never will, the same honesty a build with no llama server answers with.
`SystemLanguageModel.contextSize` was not wired through: the registry
constant stands in until a reader wants a channel round trip. The framework
is weak-linked in both xcconfigs; an OS below 26 starts, and the handshake
answers `os`.

The simulator runs the model, on a Mac with Apple Intelligence on — the host's
model answers — so the bring-up is the simulator's as much as a device's: the
welcome chat's tool turns are the quick check, since they offer a nested object
(`ask`) and a string enum (the tone), the two shapes that once named a node like
its root and failed every turn. What the VM does pin is the client's own
protocol over a mock channel —
`packages/entoli_app/test/data/local/apple_fm_client_test.dart`: the streaming,
the handoff ending, the history wording, the error map.

## Triggers

iOS refuses the process wake every other scheduling clock is — AlarmManager,
launchd — and a scheduled local notification runs no code. What the platform
does have is the due-moment notification, and that is what the clock is:
`IosReminderAlarms`
(`packages/entoli_app/lib/data/local/ios_reminder_alarms.dart`) behind
`agent_chat/reminders` and `RemindersPlugin.swift` — the arm, cancel and prune;
the notification half (posting, permission, the tap route, the present policy)
is `macos/Runner/RemindersShared.swift`, one file both Runners compile, the iOS
project referencing it across the tree. iOS keeps 64 pending requests and drops
the rest silently, so an arm that lands at the limit says so in the device log.
A one shot or a timer arms a `UNTimeIntervalNotificationTrigger`; a repeating
schedule arms a `UNCalendarNotificationTrigger` on the repeat's components —
wall-clock anchored and coalescing what a sleep swallows, the property the
`calendar` parameter of `ReminderAlarms.schedule` exists for launchd's sake. The
arm carries the trigger's label and chat id, because the notification's title
and tap route are fixed at arm time: nothing composes them later, there being no
process to compose them in.

`schedules` answers true — the system clock does deliver the moment with the
process dead — which is also what arms `ClockKind`'s diff. The turn itself
runs at the next open: the launch catch-up every missed fire already lands
in, worded "Ran late" where the wait was long. A tap of either notification
is a launch: `didReceive` stashes the chat id the pendingOpen split holds
until Dart's first `takeOpenChat` drain, the macOS plugin's shape. There is
no fire half — `fired` is empty, `takeFired` answers nothing, `doneFiring`
was holding nothing. `exactAllowed` answers true (there is no exact-alarm
permission to deny; authorization is the one gate and `notificationsAllowed`
asks it), and `canHoldTurn` answers the foreground state: a fire claimed in
the brief window after backgrounding is handed back and re-armed a
notification rather than half-run.

The prune is `getPendingNotificationRequests`: the centre enumerates its own
requests, so `staleCodes` answers the arm codes nothing wants, and `cancel`
clears the code's delivered notification beside the pending one — leaving a
delivered one behind says a trigger is there when its tap runs catch-up to
nothing. Identifiers are namespaced, `trigger.<code>` for an arm and
`chat.<id>` for a completion post, so the stale parse never sees a
completion's.

Coverage is the simulator hand-run — the suite holds no Swift tests, like
voice's receipt elsewhere here was the device's. The recipe: create a trigger
a minute out, background or kill the app and wait for the delivery, then tap
it and watch the catch-up run with the completion notification following.
With the app foreground instead the arm stays quiet — `willPresent` shows
none of it, the app's own clock running that fire a moment behind the
system's — and the completion banner answers.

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

## The SwiftUI host

**The Runner is a SwiftUI app**, as Xcode's own template makes one:
`EntoliApp` (`AppDelegate.swift`) is the `@main` `App`, its `WindowGroup`
showing the Flutter view (`FlutterPane`) and its `.commands` the menu bar
(`AppCommands`, see "The menu bar" in `../AGENTS.md`). The delegate, through
`@UIApplicationDelegateAdaptor`, is still a `FlutterAppDelegate` — `app_links`
and `record` hear the app's events through it — and owns the one
`FlutterEngine`, set up the first time anything asks for its view: the
plugins, every channel of the Runner's, and the notification delegate before
launch finishes. Scene URLs come to SwiftUI, so `.onOpenURL` and
`.onContinueUserActivity` hand them to the delegate for the plugins. There is
no storyboard and no scene delegate. The launch screen and the view's
background are `systemBackground`, so a dark device never flashes white.

The app is iOS 26 and macOS 15, the plugins' packages and the Runners'
targets alike — 26 for the continued-processing task (see "Running off
screen"). The Runner's targets say 26.0 outright rather than "the
recommended version": Flutter writes its generated plugin package's platform
from the targets', and the recommended one resolved to 15, which an iOS 26
package refuses.
