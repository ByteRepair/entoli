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
the third thing that can speak and is *not* under it, so `RunningVoice.take`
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
words. Holding Talk stops the reading instead.

The button stays up while it reads, uncovered or not: stopping must not mean
going looking for the button that started it.

**What it reads is the answer**, `finalText`: the text after the turn's last
tool call, not the "let me look" narration between calls. Voice mode reads the
narration, and has to: it speaks as the reply streams, and which text is last
is not known until the turn ends.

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
edits after the X is theirs, and what comes for it is dropped. The X shuts the
microphone at once and keeps the session until what was said before it has been
transcribed (`VoiceHeardOut`), or ten seconds pass with nothing new. Sending
ends it and drops what is still being transcribed, whose message has gone. It
ends with the composer: a question taking its place, or another chat.

It takes the microphone through `RunningVoice`, so it and voice mode end each
other. A message read aloud stops it, since the microphone would take the
reading down. Its waves are `VoiceBars`, which the voiceprint's disc draws too.

## The dock

**Voice mode has no screen of its own.** The conversation stays on the chat
page, drawn as it always is — messages, cards, approvals, the question panel —
and `VoiceDock` (`voice_dock.dart`) stands where the composer does: a
voiceprint, the word for what the session is doing, and three buttons. What is
said and what is answered are the chat's own messages, so there is nothing
else to show them in.

`VoiceSeat` (`app/voice/voice_seat.dart`) is which conversation it has taken
the composer's place in, and **it is what holds the session**: its
subscription to `voiceControllerProvider` is the last thing watching it, so a
session lasts from `open` to `close` whichever page draws the dock. The
new-chat screen draws it while the seat's `chatId` is null and the chat page
once the first words made one; the controller publishes the chat before it
selects it (`create(select: false)`), so the seat is never over a chat other
than the selected one. Selecting another conversation closes it: a microphone
open over a chat nobody is looking at is the bug. A question still takes the
composer's place, with the dock, smaller, under it.

`Voiceprint` is a disc of paper holding a row of ink bars, and
`VoiceprintMotion` the four things they do: rise with the microphone, roll
while a reply is spoken, sway while a turn runs, lie flat while the microphone
is shut. Only the last two tick; listening repaints on the level alone, so a
quiet room draws nothing and a widget test of it settles. A dock that is
starting or working **never falls still**, so a test pumping one uses
`pumpUntil`.

**The word is there because motion cannot say `starting` or `failed`**, and a
failure's own text takes its place. What a state looks like is said once:
`hushed` on `VoiceViewState`, and `word` and `voiceColour` in
`voice_look.dart`, which the voiceprint and the Stop button both read. The bars are the
edition's one accent whoever is talking; what tells the two apart is how they
move.

**Three buttons, one promise each**: Mute shuts the microphone, Stop shuts the
reply up and is dead unless one is being spoken, and Done goes back to typing,
which is the seat closing. Pausing is a flag beside the status rather than one
of its values, because a turn can be running and its reply spoken while the
microphone is shut. **It is the microphone and nothing else.**

The way in is a waveform button left of the composer's send button, drawn wherever the
platform can listen; with nothing picked it leads to Settings > Voice.
`openVoice` is that rule, and `startVoiceChat` beside it is that button on the
new-chat screen and the assistant gesture's voice view, which **makes
nothing**: the first words create the chat. Both read `voiceReadyProvider`
themselves, which they can because which models are installed is read before
the app is built (`AppSession.start` seeds `InstalledVoiceModels`); asked
lazily, the first press would have offered settings to someone with both
models. The circle gives the field its width back the moment there is a
message in it.

## Touch to speak

Voice mode listens for as long as it is on screen, which is the point of it. The
setting in `VoiceSection` is the answer for a room where that does not work: the
microphone is open only while a Talk button is held. It is what a noisy room
leaves once the loudness gate has done what it can — a recogniser transcribes
whatever is loud enough, and past some amount of room the only reliable way to
say what was meant for the phone is to say when.

**Talk replaces Mute rather than standing beside it.** They are the same promise
about the microphone made the other way round, and two of them would leave a
muted session showing a Talk button that could not be answered. So it is
`VoiceViewState.pushToTalk` and not a fourth `_Key`, and `paused` carries the
same meaning it always did — the microphone is shut. What changes is the word
for it: a microphone waiting to be asked was never paused, so the dock says
`Ready` rather than `Paused`.

The button works on pointer down and up rather than on a long press: a gesture
that has to be recognised before it fires is a gesture the microphone opens late
for, and what is said in that half second is the half nobody hears. Pressing it
stops the reply: whoever holds a button down to speak is not waiting for the
rest of the answer. Releasing it keeps the sentence it was held for, which is
`setListening(false, finish: true)`.

The setting reaches a session that is already running, through a `ref.listen`
rather than a `ref.watch`: watching it rebuilds the notifier, and a rebuild
resets the state the session is being held in. A session started with it on
never opens the microphone at all, which falls out of the rule below rather than
being arranged: every session opens shut and `_holdMicrophone` is what asks.

Pressing it stops the reply without waiting for it to be quiet, and the press
does not wait either: stopping speech is a platform call of its own, and the
whole reason the button is on pointer-down is that the first half second is the
half nobody hears.

## Taking turns

**What is said is marked as said**, `Message.spoken` on the log, and the
projection adds `spokenNote` to it: the reply will be heard, so code, paths and
URLs go in backticks and are named in words. That is what makes `speakable`
dropping them leave a sentence behind. A note on the turn rather than a voice
system prompt, since a prompt that changed between typed and spoken turns of
one chat would miss the provider's prompt cache at every switch. An edit of a
spoken say is typed, and is not marked.

## How a session talks

`VoiceController` is the session: the one microphone claim, the chat it makes,
mute and Talk, and the state the dock draws. **How it talks with the chat is a
`VoiceDialogue`** (`app/voice/`), made by the style the user set (`VoiceStyle`,
never read off which models are picked). A style is one class, `TalkStyle`: its
name, whether the models it needs are there (`voiceReadyProvider`) and the
dialogue over them. The dialogue is held before it opens, so ending a session
that is still connecting lets its microphone go at once:

- **`TurnsDialogue`**, taking turns. What is heard is `HostedChat.send(spoken:
  true)`, an ordinary turn, and the reply is read back out of the chat a
  sentence at a time. The microphone is open only while it is the user's turn.
- **`LiveDialogue`**, over a `LiveSession`: a voice that holds the
  conversation itself. `VoiceStyle.realtime` is a speech-to-speech model's,
  `VoiceStyle.conversation` one put together from a model that hears, a chat
  model and one that speaks (see "A live conversation" in
  `packages/entoli_core/lib/agent/llm/AGENTS.md`).

**A live conversation is still the chat's own messages.** The session reports
two things, each with the user's words as heard: `Answered`, which
`ChatRoom.exchange` lands as the user's spoken message and a reply with no
turn, and `HandedOff`, where the user's own words are sent as a spoken turn —
steering the one that is running where one is. **The hand-off tool takes no
argument**, so nothing a model wrote is ever shown as the user's. The voice
hears back at once, and when the turn ends it is told the reply (`liveReport`)
and says it; that summary is not logged, the reply being on screen. An
exchange while a turn runs is not logged either, the turn's reply being the
end of the thread. A question raised by the agent is reported too, and
answered on screen.

Whether the microphone stays open under the voice is the session's to say
(`canBeSpokenOver`): a realtime call cancels its own echo, the composed one
does not and shuts while it speaks, opening again while the agent works.

**A session can exist before the chat does.** `voiceControllerProvider` is
keyed on `String?`, and null is a session started from the new-chat screen;
the controller makes the chat on the first words (`VoiceStage.chat`), one at a
time however fast they come (`_creating`). The key is how the session was
opened; `_chatId` is what is spoken into, moved once by `_speakInto`, which
closes the old subscription before opening the new one. A session nobody
spoke in leaves nothing behind.

The provider is auto-disposed, and the seat is its watcher, so closing the
seat disposes the notifier, which runs `_shutdown`. `stop` (the
notification's) leaves `_chatId` alone and the seat closes on the session
going off.

**One voice session in the app, and it is written down rather than assumed.**
`runningVoiceProvider` holds whichever controller has the device, and `start`
takes it off that one before opening its own — the same thing it already did to
`ReadAloud`, which holds a speech model of its own. It holds the controller
rather than a key, because the key is how a session was opened and two can
share one.

That is not a hypothetical. The assistant gesture opens voice mode over
whatever is on screen, a running session included, and the two are not
necessarily on the same key: over a chat it is `openVoice(X)`, and the gesture's
is null. Two keys are two controllers, and before this they were two
`VoiceSession`s — two microphones and two worker isolates, where
`packages/entoli_core/lib/model/voice.dart` says there is one of each.
`BackgroundWork.listening` is a flag rather than a count, so the first of them
to end released the foreground hold the other was still relying on. It predates
deferring the chat; two keys were reachable before that too.

`release` only clears its own claim, and only while there is something to
release to: a session is shut from `onDispose`, and on the way out of the app
that runs after the registry has gone itself. What it does not make impossible
is a stale claim outliving its session, which the seat closing prevents.

**Handing over interrupts the turn the outgoing session had running.** Shutting
the microphone does not end a turn, and that is right where the conversation
is still on screen: `stop` from the notification leaves it running, because the reply is still
worth reading out and the user only asked for the microphone back. It is wrong
here. Its conversation is no longer the one on screen, and a turn that parks
on an approval or a question has nobody left to answer it — so
it ran on with the "running a turn" notification up and never ended, which is
exactly what was reported.

So `handOver` interrupts it, and the chat offers to carry it on rather than
recording it as something the user stopped — see "Carrying on an interrupted
turn" for what that means and how it is done. The session is shut *before* the
turn is, and that order is load-bearing: interrupting writes `isRunning: false`
into the chat, this session is listening to that until it is shut, and its
end-of-turn arm opens the microphone again — on the one path where another
session is trying to take it.

A session takes the device **before its models load** (`RunningVoice.take`), so
one started over another still loading ends it, rather than leaving two
microphones open. One still loading has no turn to interrupt.

**One chat per session, however fast the words come.** The microphone is open
for as long as the chat is being written down, so a second utterance arrives to
find `_chatId` still null; `_creating` holds the one in flight so the second
waits for it rather than making a chat of its own for its words to be lost in.

And what was heard is said **even if the session stops while it is being
written**. Those words were spoken while it was on, and dropping them there
would leave the empty chat this whole path exists not to make.

**Taking turns, the microphone is open only when it is the user's turn to
speak** — not while a turn runs, not while the reply is read out.
`TurnsDialogue.hearsDuring` is the rule, `VoiceController._wantsMicrophone`
asks it and `_holdMicrophone` the only thing that acts on it,
running after every state write, so turn-taking is a consequence of the status
rather than something each transition has to remember. A session opens shut and
asking it for what it is already doing is a no-op, so nothing up here keeps its
own copy of whether the microphone is open.

It is worth writing down what this replaced. The microphone used to stay open,
and the phone hears its own voice as readily as it hears the person — one
acoustic event to a recogniser — so two mechanisms downstream existed to guess
which of the two it was: the words just spoken were kept in a buffer and matched
against what came back (`isEcho`), and onset was not trusted as an interruption
until a transcription confirmed it. Both were inference about a question that
did not need asking, and neither could be reliable. Not listening cannot be
wrong about it. `isEcho`, `Speaker.speaking` and `VoiceInterrupted` went with the
machinery they were written for.

**The loudness gate is not one of these and is still here.** It answers a
different question — whether what was heard was meant for the phone at all — and
a television two rooms away is that whether or not anybody is speaking. See
"What counts as being spoken to".

What this costs is talking over a reply to interrupt it, which is now Stop:
in the dock the whole time, instant, and not a transcription anyone has to
trust.

Two arms are worth knowing. A turn that says nothing out loud — one that only
ran a command, or was aborted — never reports silence, so the status is put back
to `listening` when the turn ends rather than when the speaking does; without it
the microphone never opens again. And a session opens *shut*, then
`_holdMicrophone` opens it like any other transition: opening a capture and
closing it again is a real start and stop of the device and the system's own
indicator flashing for nothing.
