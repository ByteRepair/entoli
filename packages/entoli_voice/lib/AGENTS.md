# Voice mode

A dock in the composer's place, over a chat that was already open. It runs on the device unless the user
picks a provider's model for a half (see "A provider's models"), and which
device decides how: **the desktops run `sherpa_onnx`** — speech recognition,
speech synthesis and voice activity detection from one dependency, with the
models downloaded from the settings page rather than shipped — while **Android,
iOS and macOS also run the system's own engines** — Android's `TextToSpeech` and
`SpeechRecognizer`, Apple's `AVSpeechSynthesizer` and on-device
`SFSpeechRecognizer` — behind the one native channel contract and the same
shared Dart strategies; iOS has nothing else, while Android and macOS keep the
sherpa catalog beside them (see `macos/AGENTS.md` for the Mac's). See "The
system engines", which is also where the reasoning for that split is.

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

`PlatformLiveDevices` (`live_call.dart`) is the core's `LiveDevices`, in the two
shapes a service takes audio. A `LiveCall` (`WebRtcCall`) is one per realtime
conversation over WebRTC: a peer connection carrying the microphone's track out,
the service's voice in, and a data channel for the session's JSON. It is the
whole of the audio for such a conversation: nothing of sherpa or the system
engines runs, **WebRTC cancels its own echo on every platform**, which is why
that session can be spoken over, and the platform plays the incoming track by
itself. A muted microphone is a disabled track, which goes on being sent as
silence and keeps the device. **Only an inactive encoding lets the device go**
(`releaseMicrophone`), short of closing the call: WebRTC records for as long as
a sender is active, its track muted, stopped or removed. The level is read out of the connection's statistics (`media-source`),
ten times a second and only while the microphone is open. `flutter_webrtc` is
held below 1.6.2 as in `entoli_sync_transport`, which says why; Android needs
`MODIFY_AUDIO_SETTINGS` to pick the speaker over the earpiece.

A `LiveAudio` (`DeviceLiveAudio`, `live_audio.dart`) is the microphone and the
speaker as samples, for a service that takes those over a socket. The
microphone is `record`'s PCM stream, passed on in whole samples; the speaker
is `flutter_soloud`, the one player here that takes samples as they arrive: a
buffer stream of the `released` kind, played once and fed for the length of
the conversation, reset to hush it. **SoLoud does not say when it has played
what it was given**, so `speaking` is reckoned by the clock from the samples
handed over (`_PlayedOut`). Echo is cancelled on the phones alone, by the
recorder; on macOS it is not — see "Voice mode" in `macos/AGENTS.md` for why
the desktop microphone is shut while the voice speaks.

**A mute keeps the device, and a dictation that stops lets it go**:
`setMicrophone` against `releaseMicrophone`, on both. Stopping the recorder
under a conversation takes down the phones' voice processing and audio focus,
which the voice being played shares.

## What listens and what speaks

The core's `model/voice_model.dart` is the catalog, as const data: five
recognition models and three speech ones, each naming its files, what it costs
to fetch, and which sherpa family runs it, and the system sentinels beside them
(Android's, iOS's and macOS's). A model Entoli can run is one someone wired an
engine for, so a new entry is a line there and a case in `sherpa_voice.dart`.

Recognition models are fetched **file by file** from HuggingFace — two to four
each — which skips the fp32 copies the release tarballs carry beside the int8
ones: the SenseVoice tarball is 999 MB for a 228 MB model. Speech models arrive
as the official `.tar.bz2` and are unpacked, the way they are published. bz2
in Dart runs at about 8 MB/s, so Kokoro spends a visible minute unpacking and
the progress bar has an "Unpacking" phase of its own; the work is in an isolate
so the bar can keep moving. `dart:io`'s native gzip would be twenty times
faster, and upstream publishes no `.tar.gz`.

**Kokoro is the only multilingual speech model in the catalog**, and it is
worth writing down why the list looks thin. Piper covers over fifty languages
one model at a time, which is a language picker rather than a multilingual
model; MMS covers a thousand at rough quality and one model each. sherpa-onnx
does ship smaller multilingual ones — Supertonic, 85 MB for five languages —
that nobody has wired an engine for yet. Whisper hears 99 languages and Kokoro
answers in two (three of its 103 voices are English), and the honest fix for a
third is one more const entry.

Silero's detector is the exception that ships: 644 KB, an asset of this package
(`assets/models/`) rather than a catalog entry, because voice mode that cannot
start until a second and invisible download has finished is worse to explain
than an app that is slightly bigger. Every model sherpa takes it takes as a
path, so it is copied out of the bundle on first use. Its MIT licence is an
asset too, read into `LicenseRegistry` the way the font's OFL is.

**A word is pronounced from a dictionary.** sherpa-onnx dropped espeak-ng, which
was GPL, in 2.0, and has no rules of its own to sound a word out with: one that
is in none of a model's `lexicons` is skipped, silently. Digits are in none of
them, so `rules` spells numbers, times and money out first. Kokoro's archive
carries its dictionaries; Piper's and Kitten's is sherpa's own English one,
fetched beside the model. `FileVoiceModelStore` does not count a voice without
them as installed, which is one downloaded for an earlier engine.

## A provider's models

Either half can be a configured provider's model instead: a transcription
model (`/audio/transcriptions`) or a speech model (`/audio/speech`), OpenAI's
shape, which Groq, Ollama and the rest copied. models.dev says which models
these are by their modalities — audio in and text out with no text in, or text
in and audio out with no text out — and `ModelInfo.transcribes`/`speaks` read
exactly that, so a chat model that also hears is not offered. models.dev's own
`openai` entry lists neither whisper-1 nor tts-1; "Add model" has a kind for
each.

A pick is a provider id beside the model id it always was, `localProviderId`
being the on-device provider, as every picker already names it —
`voiceRecognitionProviderId`, `voiceSpeechProviderId`. A pick resolves to a
`TranscriptionModel` or a `SynthesisModel` (see "What a model can do is its
type" in `packages/entoli_core/lib/agent/llm/AGENTS.md`): `OnDeviceProvider`
serves the installed voice models as those, beside the downloaded text models,
and an OpenAI-shaped provider serves its audio models. The picker is the same
`ModelCatalogPage` every model is picked on, offering what each provider serves;
the downloads themselves are Settings > On-device's, beside the text models.
Every provider is in one list, `modelProvidersProvider`: the readiness gates and
pickers resolve picks against it as it changes, and the backend's registry runs
models from the same list.

**The port knows no HTTP.** `Voice.start` takes a `Hearing`, a
`Speaking` or both, each a model on the device or a provider's call (`Transcribe`,
`Synthesize`), which the resolved model hands over; `runnableModels` resolves the
settings through the backend's registry, so a provider's call runs over its
cached client. A provider's
speaker is `RemoteSpeaker`: a request per sentence, one at a time — so they
play in order, and a long reply is not a burst into a rate limit — through
the play queue `SherpaSpeaker` shares (`PlayingSpeaker`). A provider's listener
is `SherpaListener` with no model: Silero still cuts the microphone into
utterances on the device, the worker hands each back as a WAV, and it is
judged by the gate *when it ends*
— a sentence the gate would refuse is not paid for, and the room measured
while the request is out is not the room it was said in. That needs sherpa, so
iOS (`hasModelCatalog` false) can speak through a provider but not
listen through one.

**Google answers neither endpoint.** Its OpenAI-compatible surface has no
`/audio/speech` or `/audio/transcriptions` (both 404), so `GeminiClient`
calls native `generateContent` for both: speech asks for the `AUDIO` modality
and wraps the raw 16-bit PCM it returns as a WAV, its rate read off the MIME
type. Some models answer with a WAV of their own, whose samples alone are taken
(`samplesOf`). Transcription sends the WAV inline with an instruction to write
it down. What listens is not what models.dev says transcribes either — its one
audio-to-text Gemini is a Live API translator, which a request cannot reach —
so `GoogleProvider` offers its Gemini text models for listening, which hear
audio in an ordinary request, and nothing Live.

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
`conv.jsonl`. `installed()` reads the directories rather than the catalog, so a
model the catalog has since renamed still shows as taking up the space it takes
up. Cancelling a download cancels the subscription, and the store deletes the
half-written directory when its listener goes.

## Hearing and speaking

`SherpaVoice.start` loads the two models and takes the microphone's grant; what
comes back is a `VoiceSession` with the microphone still shut, and where **two
worker isolates** live. sherpa's
calls block, so on the UI isolate a Whisper encode is a frozen screen. They are
two rather than one because generating a spoken sentence takes about a second,
and a single worker would have the microphone's frames queued behind it — which
is exactly when the user is most likely to talk over the reply, and exactly the
moment the detector would be deaf.

Audio in is `record` at 16 kHz mono PCM, chunked to Silero's 512-sample window
before it is handed over. `Pcm16Reader` is what does the chunking, and it is a
class of its own because both things it gets right are invisible: a chunk is a
*view* into the buffer the platform channel decoded into, starting at byte 5 of
it on Android, and `asInt16List` refuses an odd offset outright — every frame of
every session threw, so voice mode listened to nothing at all. The other is that
a chunk does not have to end on a sample, and a byte dropped there shifts every
sample after it. Audio out is `audioplayers` over a WAV written per sentence,
into the system's temporary directory rather than the model one — which on
Android is deliberately the directory that is *not* evicted, and is the wrong
home for a file that lives for one sentence. `flutter_pcm_sound` would be lower
latency and has no Linux or Windows. **On Linux the microphone is `parecord`**,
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
