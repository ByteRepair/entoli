# Ending the utterance

**A session that never ends is a turn that is never sent**, and on a phone in a
room with anything happening in it that is the ordinary way for voice mode to
fail. `SpeechRecognizer` decides for itself when someone has stopped talking,
and its own detector is generous: a fan, a television, a conversation elsewhere
all read as speech continuing, so `onResults` never arrives and nothing is ever
handed to a turn. From Dart it is indistinguishable from a microphone that is
not working — voice mode sits there listening and apparently deaf.

The intent asks for a silence length, and that is a hint every one of those
extras is documented to be. What actually ends it is in `VoiceChannel.kt`:
**what says the person has stopped is the transcription, not the sound.**
Partial results stop changing while the room goes on making noise, so a partial
that has not moved for `QUIET_MS` is answered with `stopListening`, which is
the same call a mute makes and asks the service for what it
has.

The timer is armed only once there is a transcription to judge — on a partial
that moved, and on `onEndOfSpeech`. Never at the start of speech: a service
that streams no partials at all is a real one (Google's on the network rung
streams none on some devices), and an endpoint armed there fires `QUIET_MS`
into the sentence, asking for results before any have a chance to exist. On
such a service the only clock is the recognizer's own detector, and it ends
the utterance itself — which is what it did before any of this, and is the
honest fallback below.

**One timer and one call, and it is worth knowing what a second and a third
cost.** The first version also capped the utterance's length and escalated to
cancelling the session where `stopListening` went unanswered — three mechanisms
interleaved with the restart machine, which already has timers of its own. The
cap's arithmetic ran against a clock field that was still zero, so the timer
fired immediately, `stopListening` landed on a session that had not opened, and
the escalation raced the restart that the resulting error was already
scheduling. Two `startListening` calls in flight is `ERROR_CLIENT` before a
session opens, which walks the service list and reports "Speech recognition
could not start." — on a phone whose recogniser works fine.

So a service that ignores `stopListening` is left exactly where it was before
any of this, which is the honest fallback, and `restart` now keeps at most one
pending relisten so nothing else can stack them either.
