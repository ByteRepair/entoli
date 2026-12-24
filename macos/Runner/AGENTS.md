# The macOS Runner

The Runner's entitlements, SwiftUI entry point, window-closing rule and voice
channels. See `../AGENTS.md` for the macOS overview.

## The entitlements

Both `DebugProfile.entitlements` and `Release.entitlements` are generated files
reduced to almost nothing: Release keeps only the microphone, the location and
the calendars
(`com.apple.security.personal-information.location` and
`.calendars`, the Location and Calendar integrations) and Apple Events
(`com.apple.security.automation.apple-events`), which hardened runtime
otherwise denies (see "The DMG"), and DebugProfile only
`com.apple.security.cs.allow-jit`, since a debug build runs the VM with a JIT
and a future hardened-runtime debug signing would want it. Signing under
hardened runtime with those two entitlements is the release story: `make-dmg.sh
--sign` does it and the sandbox never re-enters through the signature by
accident. The Mac App Store — which requires the sandbox — is planned for
when enrollment happens, as a second entitlements file (`app-sandbox`,
`network.client` + `network.server` for the sync hub,
`files.user-selected.read-write` for a workspace grant made once per project)
behind an Xcode configuration of its own, not as a fork of this one. That
build re-enters the Powerbox territory deliberately, since a MAS archive
cannot ship without it.

iCloud Sync's are `iCloud.entitlements`, apart because macOS kills an app that
claims them without a provisioning profile permitting it, so no local build
may carry them; there the Sync page simply offers no iCloud. `make-dmg.sh
--sign --profile` is what does: it embeds the profile and signs with the two
files merged (`tool/macos/release-entitlements.sh`, which refuses a profile
that permits too little).

The deployment target is 15.0, iOS 18's year; it is above mlx-swift-lm's
floor of 14. FoundationModels
is weak-linked in the Debug and Release xcconfigs, since 15 does not carry
it.

## The SwiftUI host

**The Runner is a SwiftUI app.** `Launch` (`AppDelegate.swift`) is `@main`
so the model host can fork before anything of AppKit loads; everything else
is `EntoliApp`, one `Window` showing the Flutter view (`FlutterPane`), a
unified toolbar and the menu bar as `.commands`. The delegate, through
`@NSApplicationDelegateAdaptor`, is still a `FlutterAppDelegate` and owns the
one `FlutterEngine`, set up the first time anything asks for its view — the
window's content or `applicationWillFinishLaunching`, whichever comes first,
so `app_links` has its URL handler in place — with the plugins and the
channels in `Channels.swift`. The wake and quit rules stay the delegate's:
a wake launch hides the app once launched, an activation unhides it, and
SwiftUI reopens the window from the Dock. There is no `MainMenu.xib`, and no
Settings scene: the menu's Settings item is Dart's, opening the Flutter page.

## Closing the window during a turn

The agent runs in the app's own process, so the window's close — which quits
the app, its one window being its last — would kill a turn under way. While
one runs (`BackgroundWork.running`, which `TurnHold` in
`Channels.swift` answers on `agent_chat/background`),
`applicationShouldTerminateAfterLastWindowClosed` says no: the window closes,
the app stays, and the Dock says it is running in the background. Clicking
the icon (`applicationShouldHandleReopen`) or any activation brings the
window back. The decision is the delegate's rather than the window's close
because SwiftUI's close button closes the window without `performClose`,
which an override there never saw. Cmd-H is an ordinary
hide, and Cmd-Q quits at once, turn or no turn.

**One rule ends a session nobody is watching**, `AppDelegate.quitIfUnwatched`:
nobody has activated the app since it went unwatched (`watched`), no turn is
running, and a wake's own work has drained (`wakePending`). A wake launch
starts unwatched and a close during a turn makes it so; an activation, the
one signal for both, makes it watched again. The end of the last turn and
`doneFiring` each ask, so neither quits under the other's work — a wake's
drain no longer ends a Shortcuts turn started in the same session. A
Shortcuts launch is not unwatched: it is the system's to end, below.

The same hold disables automatic and sudden termination: a Shortcuts action
launches the app hidden in the background, and once the action returns —
Ask without Wait for Reply returns at once — `linkd` lets go of it and asks
for it to be ended if appropriate, which a running turn makes it not.

## Voice mode

Two engines, chosen per half the way Android's are: Apple's own on-device
pair — `SFSpeechRecognizer` asked `requiresOnDeviceRecognition`, and
`AVSpeechSynthesizer` — behind `Runner/VoiceChannel.swift`, and the sherpa
catalog the other desktops run. `MacosVoice` routes a `macos-recognition` or
`macos-speech` pick to the channel and anything downloaded to sherpa, so
nothing has to be fetched before voice mode works, and a null pick defaults
to whichever of Apple's engines the probe found. The channel is iOS's own file,
compiled into both Runners like `RemindersShared.swift`: what macOS lacks —
`AVAudioSession`, and its way of asking for the microphone — is under
`#if os(iOS)`; a language the Mac cannot hear on-device says so and points at
Dictation, whose download is what supplies one.

**sherpa's microphone is `record`, asked for no echo cancellation here.**
`record_macos` answers `echoCancel` with Apple's voice processing, which turns
the input into a several-channel stream (seven on a MacBook) that its
convert-to-16 kHz-mono step renders as pure zeros: measured, a source peak of
0.099 became an output peak of 0. Silero heard nothing, so every sherpa
listener — a downloaded model or a provider's — was deaf, while speaking
worked. The microphone is shut while a reply is read out, so nothing needed
the cancellation; the channel's own tap never asks for voice processing
either.

What the mic costs is the prompts: `NSMicrophoneUsageDescription` and
`NSSpeechRecognitionUsageDescription` in `Info.plist` are the text TCC
reads — a process asking for speech recognition without the second is
killed — and with Apple Events the only permissions a macOS build asks for.
The release entitlements carry `device.audio-input` (see "The DMG" in
`../dmg.md`); speech recognition needs no entitlement outside the sandbox.
