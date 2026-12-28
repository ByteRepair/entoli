# The system engines

A phone's own speech recognizer and speech synthesiser, behind the
`agent_chat/voice` channel, beside sherpa where the platform runs it. **Why
they went first, why sherpa came back beside them, and what the probe asks and
answers** — "The probe asks which service a session would connect to",
"The probe's answer", the manifest's `<queries>` block, the CPU-only sherpa
build, the GrapheneOS silence, `ERROR_CLIENT`'s two meanings, the rebind on
stepping down and `fail` — is in `system-engines-android.md`. Read it when
changing `AndroidVoice`'s probe, the manifest, or `VoiceChannel.kt`'s
`engines`, `languages` and `recognitionServices`.

**They are catalog entries rather than a mode.** `android-recognition` and
`android-speech` are a `RecognitionModel` and a `SpeechModel` with no downloads,
in `voiceCatalog` but not in `recognitionModels`/`speechModels`, as iOS's
`ios-recognition`/`ios-speech` and macOS's `macos-recognition`/`macos-speech`
are. That is what makes them cost nothing: every gate the app already has —
`voiceReadyProvider`, `speechReadyProvider`, the settings dropdowns,
`ReadAloud`, `VoiceController` — resolves a pick through the on-device
provider, which serves only what is installed, and a sentinel resolves without
any of them learning a new shape. A `nativeVoice` flag beside the model id
would have been a second thing every one of those had to consult, and the one
that forgot would be wrong silently.

`VoiceModel.isNative` is the whole of the routing, and it reads `engine` — the
field that already decides what runs a model, rather than a second id constant
beside it. `AndroidVoice.start` routes on it **per half**: a sentinel
recognition pick builds `NativeSpeechRecognizer`, a downloaded one builds the
same `SherpaListener` the desktops use (the `SherpaVoice` it holds, whose
`sherpaListener`/`sherpaSpeaker` are what both platforms compose their halves
through), and the speech half answers the same way — so the four pairings all
work, including a system recognizer with a downloaded voice or the reverse.
The catalog is the other half: it draws wherever sherpa runs, which is every
platform but iOS, `hasModelCatalog` false being what takes it off the page
where the engines are everything.

**What decides is whether the engine is there, not whether this is Android**,
and the answer goes into the set that already existed for the question.
`Voice.systemEngines()` asks the device — `SpeechRecognizer` needs a
recognition service installed and `TextToSpeech` needs an engine, and a phone
with no Google apps on it may have neither — and `main` folds what it says into
`installedVoiceModelsProvider` beside the models on disk. So a sentinel is
usable on exactly the terms a downloaded model is, and every gate is the
`installed.contains(...)` it already was: the ready providers, the settings
dropdown, the defaulting. "Is this Android" was the first version and it was
wrong on a real phone; a `nativeVoiceEnginesProvider` beside the installed set
was the second, and it was the thing this section's own rule warns about — a
second question each gate had to remember, silently wrong in the one that
forgot.

It is on `Voice` rather than beside it because that port is already per-platform
and already built in `platformVoice`, which keeps it resolving
`Platform.isAndroid` once instead of twice and leaves the app's `platform.dart`
with no member exposed any way but its own. `FakeVoice` is then the test seam,
so `TestApp.create` takes `nativeVoice` and nothing parallel has to be
overridden.

So **each side is defaulted on its own**. A phone with a synthesiser and no
recognition service gets the speaking half and leaves the listening half
unpicked, which is the honest answer: read-aloud works, the composer's voice
button stays away. A sentinel pinned by hand or carried in a `settings.json` is
refused by the same set, so it needs no rule of its own.

The default is filled by `ModelRoles.resolve`, which takes the on-device
provider's own suggestion for each voice slot — a downloaded model first, the
sentinel where nothing is — and **not written to disk**. A file that names
something is left as it is; only a null is read as "the system one". Saved, it
would be a pick the user never made, following their data to a machine where it
means nothing — and it would take the ability to say "no pick yet" away from
the platforms that have an answer for it.

## What is asked, and what to do when it is refused

See `system-engines-requests.md` — `EXTRA_PREFER_OFFLINE` and the language as
the two things a phone refuses, the three-shape ladder, why asking first is the
slower one, `checkRecognitionSupport` and `triggerModelDownload`, the tag
stripped and `EXTRA_CALLING_PACKAGE`, fast refusals dressed as silence, and the
remaining codes in three kinds. Read it when changing `VoiceChannel.kt`'s `ask`
ladder or the recognition intent.

## Which language it is asked in

See `system-engines-language.md` — `voiceLanguage` in `settings.json`,
`VoiceChannel`'s one field for both halves, the synthesiser as the source of the
list, a language being a new session, and `setLanguage`'s code checked with a
`Log.w`. Read it when changing `voiceLanguage`, `asked()` or the settings
page's language field.

## Ending the utterance

See `system-engines-utterance.md` — a generous detector that never ends a turn,
a partial that has not moved for `QUIET_MS` answered with `stopListening`, when
the timer is armed, and what a cap and an escalation cost. Read it when
changing `endpoint` and `armEndpoint`, or `restart` in `VoiceChannel.kt`.

## What counts as being spoken to

See `system-engines-listening.md` — `LoudnessGate` in
`packages/entoli_core/lib/model/loudness.dart`: why no absolute number, the bar
as a share of the voice, the floor as the quietest of the last two blocks, and
`level`. Read it when changing `loudness.dart` or what a listener measures.

## One listener, two engines

In `system-engines-listening.md` — `MicrophoneListener`, what a subclass
supplies, one 32 ms reading from the sherpa half against `onRmsChanged`, and
`SpeechFailures` on the speaking side. Read it when changing
`voice_strategies.dart` or adding an engine.

## Mute is the user, not the conversation

See `system-engines-session.md` — a mute that finishes the utterance,
`setListening(false, finish: true)`, what a shut microphone flushes and the one
place that drops it, and the flags set before the hop. Read it when changing
`ComposedVoiceSession` or `setListening`.

## Per side, not per session

In `system-engines-session.md` — `Listener` and `Speaker` in
`voice_strategies.dart`, `ComposedVoiceSession`, why `AndroidVoice` is a dozen
lines, and `read_aloud`'s null `Listener`. Read it when changing
`voice_strategies.dart` or `android_voice.dart`.

## The Kotlin

See `system-engines-kotlin.md` — `VoiceChannel.kt` on the cached engine against
the application context, the `wantListening` restart posted rather than called,
silence not being a fault, the synthesiser answering only once it is up with
its five-second watchdog, `send` posting off the binder thread,
`nativeVoiceCalls`, the microphone grant and `VoiceService` untouched. Read it
when changing `VoiceChannel.kt`.
