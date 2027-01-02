# Voice mode

A dock in the composer's place, over a chat that was already open. It runs on the device unless the user
picks a provider's model for a half (see "A provider's models"), and which
device decides how: **the desktops run `sherpa_onnx`** — speech recognition,
speech synthesis and voice activity detection from one dependency, with the
models downloaded from the settings page rather than shipped — while **Android,
iOS and macOS also run the system's own engines** — Android's `TextToSpeech` and
`SpeechRecognizer`, Apple's `AVSpeechSynthesizer` and on-device
`SFSpeechRecognizer` — behind the one native channel contract and the same
shared Dart strategies, with the sherpa catalog beside them (see
`macos/AGENTS.md` for the Mac's, `ios/AGENTS.md` for the phone's). iOS also
offers MLX's Whisper and Phonon where `EntoliMLX` runs (`mlx_voice.dart`);
the Mac does not yet. See "The system engines", which is also where the
reasoning for that split is.

**A voice turn is an ordinary turn, and that is the constraint the rest is
written to keep.** Taking turns, `VoiceController` hands what it heard to
`HostedChat.send` and reads the reply back out of the chat; in a live
conversation the voice hands the agent the user's own words the same way (see
"How a session talks" in `packages/entoli_app/lib/ui/voice/AGENTS.md`): same
`TurnSettings`, same model, same approve mode, same tools — `bash`, `task`,
`ask_user`, the lot — and the same records in `conv.jsonl`, so threads, resume
and rewind all work on a conversation that was spoken. Nothing in the backend
knows voice mode exists. Leaving it leaves a chat to read, and a chat being read
can be carried on out loud.

So voice mode is a *view* of the chat page rather than a screen: the approval
banner, the question panel and the sub-agent strip are the page's own, with
`VoiceDock` where the composer is.

The port this package implements, and its entry point, are in `../AGENTS.md`.

**Android ships the libraries and downloads the models, like the desktops** —
see "Android's libraries" in `../AGENTS.md` for what that adds to the APK.

## Live calls

See `live-calls.md` — `PlatformLiveDevices`, the WebRTC `LiveCall` and its
`media-source` level, the sample-based `LiveAudio` over SoLoud, and mute against
release. Read it when changing `live_call.dart` or `live_audio.dart`.

## What listens and what speaks

See `voice-models.md` — the catalog and its sentinels, how each model is
fetched and unpacked, why Kokoro is the only multilingual speech model, Silero
as a bundled asset, and the lexicons a voice needs to pronounce a word. Read it
when changing `voice_model.dart`, `sherpa_workers.dart` or
`file_voice_model_store.dart`.

## A provider's models

See `provider-models.md` — the audio endpoints and the modalities that pick
their models, picks resolving to `TranscriptionModel`/`SynthesisModel`, the
`Hearing`/`Speaking` the port takes, `RemoteSpeaker` and `WorkerListener`, and
Google's native `generateContent`. Read it when changing how a provider's model
listens or speaks.

## The system engines

The system engines are in `packages/entoli_voice/lib/system-engines.md`: the
Android probe and its sentinel, "What is asked, and what to do when it is
refused", "Which language it is asked in", "Ending the utterance", "What counts
as being spoken to", "One listener, two engines", "Mute is the user, not the
conversation", "Per side, not per session" and "The Kotlin". Read it when
touching `android_voice.dart`, `voice_strategies.dart` or `VoiceChannel.kt`.

## Where the models live

`<cacheDir>/models/{stt,tts}/<id>/`, and **outside the data directory** for a
reason bigger than tidiness: the app's `backup.dart` zips that directory whole,
so a Kokoro and a Whisper base in it would put three hundred megabytes of
bytes-you-can-fetch-again into every export — and a restore, which *replaces*
the data directory, would drag them between machines and wipe whatever was
already downloaded. Outside it, both are true by construction rather than by a
rule in `writeBackup` that someone has to remember.

A downloaded Linux is beside them, at `<cacheDir>/rootfs/<id>/`, and it is there
for exactly the same two reasons — see "A whole Linux under proot" in
`packages/entoli_shell/lib/AGENTS.md`.

`entoli_paths` answers `<cacheDir>` beside the data directory, and the app's
`cacheDir()` (`core/platform/host.dart`) puts `$ENTOLI_CACHE` over it; see
"Where the app's data lives" in `packages/entoli_paths/lib/AGENTS.md` for each
platform's answer.

**Android's cache is evictable**: `getCacheDir()` is what the system empties
under storage pressure and the Clear Cache button clears, and a 140 MB model
the user deliberately downloaded must not go that way. `FilesChannel` stages
shares in `cacheDir`, where losing a copy is harmless; this is not that. So
voice models live under Android's support directory, a sibling of the
`app_flutter` tree the data directory lives under: outside the backup, and
not thrown away.

A `.complete` marker is written last in each model's directory, and it is the
whole of what "installed" means — the same trick `turnEnd` plays in
`conv.jsonl`. Beside it, `model.json` records what the model is, as the LLM
store's do (the core's `ModelRecords`): the record lists it, not the catalog,
so one the catalog drops still runs until deleted, and workers are handed the
record rather than an id. `VoiceModelStore.modelOf` is the one lookup. Cancelling a download cancels the subscription, and the store deletes the
half-written directory when its listener goes.

## Hearing and speaking

`OnDeviceVoice.start` loads the two models and takes the microphone's grant; what
comes back is a `VoiceSession` with the microphone still shut, and where **two
worker isolates** live. sherpa's
calls block, so on the UI isolate a Whisper encode is a frozen screen. They are
two rather than one because generating a spoken sentence takes about a second,
and a single worker would have the microphone's frames queued behind it — which
is exactly when the user is most likely to talk over the reply, and exactly the
moment the detector would be deaf.

**Which worker listens is the model's engine.** `OnDeviceVoice.listener`, which
`AndroidVoice` and `MacosVoice` call too, switches on `model.engine`:
TinyASR's worker (`tinyasr_voice.dart`) for `tinyasr`, sherpa's
(`sherpa_workers.dart`) for `sherpaEngines`; both speak one protocol, so `WorkerListener` drives either. MLX's Whisper is sherpa's worker with
Silero alone, handing each utterance to `agent_chat/mlx`'s `transcribe`; the
model is evicted when the listener goes, and MLX's Phonon speaks through
`MlxSpeaker`, a `RemoteSpeaker`. Neither queues behind MLX's text generation. TinyASR's is handed every installed pack as a
`[code, tzf]` pair and the model's own shared tinylid path, loads only the pack
a language or detection needs, and frees the previous one when another is
loaded. It asks tinylid over the languages each installed pack declares (its
catalog entry), and the winner names both the pack and the session language. It ends a
turn where its end-of-turn head says the sentence ended, rather than at
Silero's pause, and starts a fresh session after each flush. A build without
the library refuses with `tinyAsrNotInThisBuild` and settings hide the packs
(`Voice.engines` leaves `tinyasr` out, a file check at startup that also starts
the Silero copy); only the worker loads the
library, so one that will not load or is another version fails the listen.

Audio in is `record` at 16 kHz mono PCM, chunked to Silero's 512-sample window
before it is handed over. `Pcm16Reader` is what reads a chunk into samples, and
it is a class of its own because both things it gets right are invisible: a
chunk is a *view* into the buffer the platform channel decoded into, starting
at byte 5 of it on Android, and `asInt16List` refuses an odd offset outright —
every frame of every session threw, so voice mode listened to nothing at all.
The other is that a chunk does not have to end on a sample, and a byte dropped
there shifts every sample after it. Audio out is `audioplayers` over a WAV
written per sentence, into the system's temporary directory rather than the
model one — which on Android is deliberately the directory that is *not*
evicted, and is the wrong home for a file that lives for one sentence.
`flutter_pcm_sound` would be lower latency and has no Linux or Windows.
**On Linux the microphone is `parecord`**,
which `record` shells out to — `pulseaudio-utils`, which a PipeWire system *does
not* have; it ships `pw-record` beside its own daemon instead. So
`LinuxRecorder`, which `registerVoice` installs, sits under `record`'s platform
interface, asks `PATH` for `parecord` first and `pw-record` where it is missing
— the stock implementation verbatim where the first is found, the argv
translated where it is not — and says which packages to install where there is
neither, rather than the bare `ProcessException` the missing binary used to
arrive as.

**Only text parts are spoken**, and sentence by sentence as they stream, so the
first sentence is being read while the rest of the reply is still being written.
What of a reply is said, and what keeps that cheap on a reply still growing, is
`speech-text.md`: `speakable`, `SpeakableText` and `SentenceSplitter`.

A sentence is generated ahead of being heard, so **the queue running dry is not
the end** — the session only says it has fallen silent once nothing is still in
the worker. Without that count a fast model reports silence between every two
sentences, which in voice mode flickers the voiceprint and in a message being
read out would stop it after the first sentence. The WAV of what is playing is
kept until something else is: `play` returns when playback *starts*.

**Nothing here has to tell the reply from the room**, because the microphone is
shut while one is being read out — see "Taking turns" for what that replaced and
what it costs. Stop, in the dock, is how a reply is cut off.
