# Mute is the user, not the conversation

**Mute mutes the person, the way it does on a call.** The reply being read out
goes on being read out, the next turn still runs, and — the part that is easy to
get wrong — what was already being said into the microphone is handed over
rather than dropped. Somebody who speaks and then mutes is saying they have
finished talking and is waiting for an answer; a mute that threw that sentence
away left the turn unsaid and voice mode looking broken.

That is `setListening(false, finish: true)`: `stopListening` rather than `cancel`, so the service delivers
what it has. Sherpa honours it too — the detector is holding a segment that no
further audio is coming to end, so the worker is told to flush it.

In a conversation that is one utterance, since it starts a turn a second would
interrupt. A session that only listens (dictation) keeps everything said before
the shut, which may be several sentences behind a slow provider, until the
listener says `VoiceHeardOut`.

**Everything else a shut microphone flushes is dropped**, and that rule is
`ComposedVoiceSession`'s. Neither engine stops on the instant it is asked to: a
cancelled `SpeechRecognizer` session hands back what it had, and audio already
given to sherpa's worker decodes after the recorder is released. Forwarded, that
is words nobody spoke into a microphone that is off, landing in the middle of
somebody else's turn. The session owns `setListening` and owns the event stream,
so it is the one place that knows both — and the flags are set before the call
goes down, since what the engine does with the request takes a platform hop and
what it flushes in between is exactly what this drops. Written in each
`Listener` instead it was two copies, and the second one was not written: the
sherpa path forwarded what its worker decoded after the recorder had gone. A
failure is not covered by it, since it is why the microphone is doing nothing.

Kotlin still guards `onRmsChanged` on `wantListening`, and that is about traffic
rather than about the rule: it is a codec encode and a main-thread hop many
times a second, and the microphone is shut for most of a conversation.

## Per side, not per session

`SherpaVoice` used to be one class holding a microphone, two workers and a play
queue, and a native engine could not be half of that. So listening and speaking
are `Listener` and `Speaker` in `voice_strategies.dart`, and
`ComposedVoiceSession` holds one of each and wires them together. Neither half
knows which the other is.

The split was built to let the two kinds mix per side, which Android and macOS
do — a system recognizer with a downloaded voice, or the reverse. It earns its
keep anyway, twice: `AndroidVoice` is a dozen lines because the session, the
shut-microphone rule and the silence reporting were already somewhere neither
engine owned, and `read_aloud` gets a speak-only session by passing a null
`Listener` rather than by either engine knowing what reading one message out is.
