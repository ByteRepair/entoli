# The Kotlin

`VoiceChannel.kt`, registered on the cached engine against the application
context like the channels beside it — the engine outlives the activity. Three things
about it are not obvious:

**`SpeechRecognizer` hears one utterance and stops.** Continuous listening is a
`wantListening` flag and a restart from `onResults`/`onError`, posted rather
than called where it happens: the old recognition is still running inside the
callback, and starting the next one there is what `ERROR_RECOGNIZER_BUSY` is.

**Silence is not a fault.** A room with nobody talking in it produces
`ERROR_NO_MATCH` or `ERROR_SPEECH_TIMEOUT` every few seconds, so those restart
without a word — unless they come back near-instantly twice running, which the
fast refusals in `system-engines-requests.md` cover. `ERROR_INSUFFICIENT_PERMISSIONS` is the one that
stops.

**The synthesiser answers only once it is up.** `TextToSpeech` is constructed
long before its init callback runs, and a `speak` in that window returns an
error code and no callback — Dart would count an utterance that never happened,
and a `_pending` that never drains is a queue that never reports itself silent,
which is the status stuck on `speaking` and a microphone that never reopens.
So Kotlin says `speechReady` when init succeeds, and Dart holds what it is
handed until then; an engine that has not answered within five seconds is said
rather than waited for. One utterance failing is likewise not the engine
failing: `speechUtteranceError` drops just that sentence, and three in a row
with nothing heard between them are what fail the session.

**`TextToSpeech` answers on a binder thread**, and a `MethodChannel` may only be
touched from the main one. Everything Dart hears goes through `send`, which
posts. Invoked where it happened it would be a crash in the one path nothing on
a desktop exercises.

`nativeVoiceCalls` is the Dart mirror of the same constraint from the other
end: `setMethodCallHandler` takes one handler and two strategies each setting
one would leave the second overwriting the first, so `PlatformModelChannel`
owns the handler and the strategies subscribe to its broadcast stream.

No new permissions — `RECORD_AUDIO` was already declared and the synthesiser and
recognizer need none. The **grant** is a different matter: `SpeechRecognizer`
reports the lack of one as an error rather than asking, and nothing else on the
native path would ask at all. `openMicrophone` in `voice_strategies.dart` asks
for both kinds of listener through `AudioRecorder().hasPermission()` — the only
thing in the app that can — and the native branch throws the recorder away
again.

`VoiceService` is untouched. The microphone still needs holding for as long as
voice mode is listening; only the engine behind it changed.
