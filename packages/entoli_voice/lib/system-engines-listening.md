# What counts as being spoken to

**Both engines are generous about what counts as speech**, in their own ways: a
system recogniser transcribes a television two rooms away, and Silero calls
plenty of it voice. Every one of those was a turn. So an utterance is judged
after the fact by `LoudnessGate` in the core's `model/loudness.dart` — fed by
`MicrophoneListener` from whatever its engine reports, and asked at each result.

**There is not a single absolute number in it, and the first version's bug is
why.** It compared the utterance against the room plus a fixed margin, in the
units `onRmsChanged` reports — whose documented -2..10 is a typical range and
not a contract. On a device reporting a narrower one the margin was unreachable,
so nothing was ever loud enough and voice mode answered nobody. A gate that can
be wrong that way is worse than no gate: it fails silently, and it looks exactly
like a broken microphone.

So the bar is a share of how loud this person turns out to be, measured rather
than assumed. Nothing is refused until a voice has been heard to compare
against, so the first utterance always carries whatever it was; that utterance
sets the level and the bar is a fraction of it. A level set by the wrong thing
corrects itself upward, since a real voice is louder than the television that
set it, and downward, since the level decays at every judgement — one shout is
not the bar for the rest of the session.

What is left of the room is the **floor** the utterance is measured above, and
that is a minimum rather than an average: a floor that follows what it hears
climbs into a long sentence and reports that nobody said anything. It is the
quietest reading of the last two blocks, so it takes a genuinely quieter room to
move it and no amount of talking will. That is also why nothing tells the gate
where speech began any more — it does not need protecting from it.

The same measurement is what `level` follows, against the loudest anything has
been rather than against a scale, so the voiceprint moves the same amount in a quiet
room and a noisy one.

## One listener, two engines

`MicrophoneListener` is what a `Listener` with a microphone behind it is made
of, which turned out to be everything except the engine: the event stream, the
level, and the gate. It exists because the gate did not — it was written for the
system recogniser and lived in that class, so the desktops answered the
television for as long as Android had stopped. An engine now gets it by being a
listener rather than by remembering to be one, and what a subclass supplies is
only what its engine gives it: readings through `measured` and words through
`heard`. The sherpa half measures one reading per
detector window — 32 ms of audio whatever size the platform's chunks are — on
the `decibels` scale; the Android half passes `onRmsChanged` through. Since
neither number is compared against anything absolute, one gate serves both.

`SpeechFailures` is the same story on the speaking side: one sentence lost is
not a broken engine and three in a row is, which was the system synthesiser's
rule and only its own — so on the desktops one sentence a voice would not say,
or one wav the player refused, ended voice mode. The sherpa worker also answers
every sentence now, including the ones it generates no samples for: a sentence
that came back as nothing left the count standing, so the queue never drained,
silence was never reported — and with it the status that puts the microphone
back. A reply that said nothing would have ended the conversation.
