# The iOS half

## The icon

See `Runner/entoli.icon/AGENTS.md` — the icon package, the same files as
macOS's. Read it when changing the icon. The launcher switching being Android's
`activity-alias` alone, only the default has a copy here.

## Export compliance

See `Runner/AGENTS.md` — the export-compliance keys and the App Store France
condition. Read it when changing `Info.plist` or encryption compliance.

## iCloud

See `Runner/AGENTS.md` — the iCloud entitlements, container and push background
mode. Read it when changing iCloud Sync's native configuration.

## Privacy declarations

See `Runner/AGENTS.md` — the usage strings, `PrivacyInfo.xcprivacy` reasons and
Health entitlement. Read it when adding a permission, plugin or native library.

## Why no host shell

See `ish.md` — why iOS runs an emulator instead of a shell, the fork and the
fault handler. Read it when changing the emulator or how the app links it.

## The iSH driver

See `ish.md` — `IshShell`, the dispatcher script it keeps, thread rules and
pipes. Read it when changing the iOS shell or its FFI bridge.

## Bring-up status

See `ish.md` — what runs on the simulator, how the framework is wired and what
is left for a device. Read it when changing the iSH build or link wiring.

iSH (iOS's emulator) builds with `tool/ios/ish/build.sh`. It inits the
submodule at `tool/ios/ish/src/` and its `deps/` submodules, then compiles the
core (libarchive included), the FFI bridge and the guest's vdso into an
XCFramework. Needs macOS and Xcode; see "Bring-up status" in `ish.md` for why
the app build never runs it. `git submodule update --init --recursive` fetches
the source — a clone without it has an empty `src/`.

## The interrupt, and its escalation

See `ish.md` — how a stop reaches the guest, live output, hangup and worker
ownership. Read it when changing cancellation, timeouts or the guest worker.

## Voice mode

Voice mode is Apple's engines beside three downloaded kinds, macOS's two and
MLX's:
sherpa's catalog (`sherpa_onnx`'s own iOS frameworks), TinyASR's packs (its
fork's `TinyAsr.xcframework`, embedded by `tool/ios/embed-tinyasr.sh`) and
MLX's Whisper and Phonon (in `EntoliMLX`, over `agent_chat/mlx`; see
`mlx-channel.md`). `IosVoice` extends `AndroidVoice`, so the routing per half
is the same code. Apple's engines answer the same `agent_chat/voice` contract
`VoiceChannel.kt` answers on Android — `VoiceChannel.swift` (see "Voice mode"
in `macos/AGENTS.md`) — through the Dart `Native*` strategies.
A session's two models are held against the memory left beside the loaded MLX
text models and refused at the start where they do not fit (`VoiceMemory`,
through `MemoryCheckedVoice`): an iPhone ends an app past its limit. The one
audio session is set by three owners — Apple's recognizer, `record` and
`audioplayers` — so all three ask `ios_audio_session.dart`'s category.
Apple's recognition is on-device `SFSpeechRecognizer` only and synthesis is
`AVSpeechSynthesizer`, so no audio leaves the device — the transcript does, to
the chat's model like any typed message, which is what both usage strings say —
and the languages the settings offer are the on-device intersection.
`NSMicrophoneUsageDescription` and `NSSpeechRecognitionUsageDescription` are
the two keys this rides on; both grants are asked at the first listening turn
and a refusal is the session's failure to show, not a state anything
remembers; the next launch re-probes. Apple's endpointing is level-based (the
shortcut the Touch-to-speak toggle covers); a downloaded model's is Silero's,
as everywhere sherpa runs. The
simulator cannot run the recognizer on the iOS 26 line at all — no dictation
"Assistant" assets exist there in any mode, and the task dies with
`kLSRErrorDomain Code=300 "Failed to initialize recognizer"` — so voice's
hand-run was always a real device's, the same hardware run the commands want;
the grants, a spoken turn, mute and read-aloud are its recipe.

## The Apple model

See `Runner/AGENTS.md` — `AppleFmChannel`, the `SystemLanguageModel` provider,
its limits and decisions. Read it when changing the Apple model channel or
`ModelInfo.holdsTurns`.

## The MLX models

See `mlx.md` — MLX's catalog, runtime, conversation cache, channel, budget and
build. Read it when changing MLX models, their channel, memory limits or build.

MLX for iOS and macOS builds with `tool/apple/mlx/build.sh`.

## The rootfs

See `ish.md` — the Alpine image, its catalog entry and unpacking into iSH's
fakefs. Read it when changing the rootfs download or install.

## The workspace inside the guest

See `guest.md` — the `/root` mask, the data-dir bind, per-project `/root`,
read-only mounts and file locks. Read it when changing how the guest sees the
host filesystem.

## The workspaces in the Files app

See `WorkspaceProvider/AGENTS.md` — the File Provider extension, App Group data
directory and Show in Files. Read it when changing the Files app integration.

## Triggers

See `Runner/AGENTS.md` — `RemindersPlugin`, the due-moment notification clock,
the 64-request limit and the prune. Read it when changing iOS reminders or
their notifications.

## Tools the host runs

See `host-tools.md` — `HostTools`, the host shims, download and grep limits.
Read it when changing the host-offloaded tools or their shims.

## Running off screen

See `Runner/AGENTS.md` — `WorkHold`, the continued-processing task, progress
heartbeat and its stop. Read it when changing background execution.

## The SwiftUI host

See `Runner/AGENTS.md` — `EntoliApp`, the delegate, the engine and the iOS 26
targets. Read it when changing the Runner's SwiftUI entry point or targets.

## The menu bar

`entoli_menu`'s SwiftUI commands are the app's menus here as on macOS (see "The
menu bar" in `packages/entoli_app/lib/ui/AGENTS.md`): iPadOS draws them in its
menu bar, and each item's keys are a keyboard shortcut, so an iPhone with a
keyboard gets the same keys, the ⌘-hold sheet lists them, and Flutter's key
handler stands down for them.

The sidebar keeps its Profile, Marketplace and Settings here: the menu bar
hides until asked for, and is not there at all without a pointer.

## Shortcuts

The App Intents are `macos/Runner/EntoliIntents.swift`, compiled here too;
`AppDelegate` registers the bridge with the implicit engine. See "Shortcuts"
in `macos/AGENTS.md`. What differs here is time: an intent that launches the
app in the background has seconds before iOS suspends it, so a long turn
asked for with Wait for Reply is cut short unless the app is in front.
