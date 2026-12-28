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

See `privacy.md` — each `Info.plist` usage string and what raises it, the
Health entitlement, and the required-reason APIs `PrivacyInfo.xcprivacy`
declares. Read it when adding a permission, plugin or native library.

## The Apple model

See `apple-fm.md` — `AppleFmChannel.swift` and `AppleFm`, the
`SystemLanguageModel` provider, the `holdsTurns` gate that keeps it to short
asks, and the simulator run. Read it when changing the Apple model channel.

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

See `off-screen.md` — `WorkHold`, the continued-processing task, its progress
heartbeat, stop and expiry, and why MLX stops instead. Read it when changing
background execution.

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
