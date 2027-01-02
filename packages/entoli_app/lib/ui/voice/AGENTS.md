# Voice mode, on screen

## Reading one message out

The row under a message has a speaker button, and it is **not voice mode**: no
microphone, no recognition model, nothing said back into the conversation. That
is `recognition` being null on `Voice.start` — a session with nothing to listen
with — rather than a second port, since what it does is the half of a session
that already existed.

`ReadAloud` owns it, and owns exactly one thing being read at a time. The
preview beside each voice picker in settings goes through the same notifier
under an id of its own, so no two can talk over each other and a second copy of
the model is never loaded to do it. It names the model and voice to read with
(`VoicePick`) and the notifier has the backend resolve them: what the settings
page resolves is only for looking at, and has no client to run. Voice mode is
the third thing that can speak and is *not* under it, so a session starting
stops it first: a message still being read out when the composer's voice button
is pressed would be a second speech model in a second isolate, and two voices at
once. Both buttons that read something out go through `readAloud`, which is
`toggle` plus the snack bar its failure needs — the notifier has no `Scaffold`
to say it in, which is why it answers with a string. The session is let go the
moment the message has been read — a speech model is a hundred megabytes of a
phone's memory to hold for a button nobody may press again — and what says it
has been read is the session falling silent, since nothing above it can tell
generating from playing.

A message can be read out over a running session too, and the session's
microphone is shut until it ends, since it would take the reading for the user's
words.

The button stays up while it reads, uncovered or not: stopping must not mean
going looking for the button that started it.

**What it reads is the answer**, `finalText`: the text after the turn's last
tool call, not the "let me look" narration between calls. Voice mode reads the
narration, and has to: it speaks as the reply streams, and which text is last
is not known until the turn ends.

**A message being read has the bar above the composer**, under the offer to
carry on: `ReadAloudBar` (`ui/chat/widgets/read_aloud_bar.dart`) draws what
`ReadAloudPlayback` (`app/read_aloud_playback.dart`) holds — play and pause,
the wave that is also the scrub bar, and the speed, which a pause replaces with
Stop. No engine can jump inside speech already made, so a seek, a rate the
engine's `setRate` answers false to, and a pause it has no `canPause` for are
all the rest said again from a word of the message. `SpeechPlayback`
(`packages/entoli_core/lib/model/voice.dart`) is the progress and rate every
session exposes for it, counted over the batch the engine was last handed.
Its `loudness` is what the wave is drawn from: `SpokenWave`
(`app/spoken_wave.dart`) keeps how loud each stretch was when heard, the bar
being read on follows it live, and what has not been heard is a low flat row
in `outline`, since `outlineVariant` is all but the strip's wash. Generated
speech measures it from the audio; the platform synthesiser gives none, so
there it is guessed from the letters being said. The settings preview is read through the same playback and shows no bar.

## Dictating into the composer

The microphone button left of the voice button writes what is said into the
field, and it is **not voice mode** either: nothing is sent and nothing is
answered.

**It streams where the provider can** (`app/voice/dictation_models.dart`): with
the streaming model of whichever provider hears voice mode in the picked style
(`TalkStyle.hearsWith`), the realtime one under Realtime, which is why dictation
has no setting of its own.
Without one it is `Voice.start` with `speaking` null, so no speech model is
loaded, and each utterance is transcribed once said.

`Dictation` (`app/voice/dictation.dart`) is the session, its states and when it
ends, and writes to a `DictationPad`. The composer's is `DictatedWords`: the
utterance being said stands at the caret as a draft, replaced as more of it is
heard, and what is written before it is the provider's context. The field is
disabled while it is on, so the two never edit it at once; a draft the user
edits after the X is theirs, and what comes for it is dropped. The X lets the
microphone's device go at once, whichever engine hears it, and keeps the
session until what was said before it has been
transcribed (`VoiceHeardOut`), or ten seconds pass with nothing new. Sending
ends it and drops what is still being transcribed, whose message has gone. It
ends with the composer: a question taking its place, or another chat.

Each session, this one's or voice mode's, takes the one `Microphone`
(`app/voice/microphone.dart`), so each ends the one before it, and opens once
everything before it has let go. A message read aloud stops it, since the
microphone would take the reading down. Its waves are `VoiceBars`, which the
voiceprint's disc draws too.

## The dock

**Voice mode has no screen of its own**, and `VoiceDock` (`voice_dock.dart`)
stands where the composer does. `VoiceSeat`, the voiceprint, the word for the
state, the three buttons and the way in are in `dock.md` beside this file.

## Touch to speak

Voice mode listens for as long as it is on screen, which is the point of it.
Touch to speak is the answer for a room where that does not work — a car with
passengers, a noisy room: a recogniser transcribes whatever is loud enough,
and past some amount of room the only reliable way to say what was meant for
the phone is to say when.

**It is Mute, and nothing else**, so it is in every session rather than a
mode. The microphone button (`_TalkKey` in `widgets/voice_controls.dart`)
opens a shut microphone on the press, held or tapped alike, so the first word
is never clipped, and only the release tells them apart: a press longer than
`kLongPressTimeout` (500 ms, iOS's and Flutter's long press) shuts it again
on letting go, a shorter one leaves it open, the toggle. A press on an open microphone mutes it. Letting go is the
end of the utterance, since muting hands over what was being said (see "Mute
is the user, not the conversation" in `packages/entoli_voice/lib/system-engines.md`),
so nothing waits for silence, which is when someone else's reply got in. A
held press glows round the button in the accent, swelling with the level, so
it is plain the microphone is open under the finger; a long press shows no
tooltip. A key or a screen reader activating it still toggles.

Settings > Voice > Start voice mode muted opens a session muted, which is
what makes it usable with company. Its key in `settings.json` is
`voiceTouchToSpeak`, the name it had, kept rather than migrated. There is no
state for any of it but `paused`, and a change of the setting is the next
session's.

## Taking turns

**What is said is marked as said**, `Message.spoken` on the log, and the
projection adds `spokenNote` to it: the reply will be heard, so code, paths and
URLs go in backticks and are named in words. That is what makes `speakable`
dropping them leave a sentence behind. A note on the turn rather than a voice
system prompt, since a prompt that changed between typed and spoken turns of
one chat would miss the provider's prompt cache at every switch. An edit of a
spoken say is typed, and is not marked.

## How a session talks

`VoiceController` is the session and speaks with the chat through a
`VoiceDialogue` — in `dialogue.md` and `session.md` beside this file.

`dialogue.md` beside this file — `VoiceStyle`, `TalkStyle` and its slots,
`TurnsDialogue` and `LiveDialogue`, and what a live conversation tells the
chat: `Answered` and `HandedOff`, `VoicePrompts` answered aloud, `hand_off` and
its `later`, `send_now`, why only the user answers, `voiceContext`,
`liveProgress` and `liveTyped`, and `canBeSpokenOver`.

`session.md` beside this file — a session before the chat it makes
(`VoiceStage.chat`), `VoiceSeat`, what ends a session and what becomes of its
turn (`close` and `giveWay`), one chat per session, the microphone's
turn-taking (`TurnsDialogue.hearsDuring`), what it replaced (`isEcho`,
`Speaker.speaking` and `VoiceInterrupted`), the loudness gate, Stop, and why
silence is not the end of a turn.
