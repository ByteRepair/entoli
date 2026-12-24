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

**Voice mode has no screen of its own.** The conversation stays on the chat
page, drawn as it always is — messages, cards, approvals, the question panel —
and `VoiceDock` (`voice_dock.dart`) stands where the composer does: a
voiceprint, the word for what the session is doing, and three buttons. What is
said and what is answered are the chat's own messages, so there is nothing
else to show them in.

`VoiceSeat` (`app/voice/voice_seat.dart`) is which conversation it has taken the
composer's place in, and **the one owner of the session** (see "How a session
talks"): it lasts from `open` to `close` whichever page draws the dock. The dock
is handed what to draw (`SeatedVoice`) and watches nothing, so on its way out it
goes on showing what it last did. The new-chat screen draws it while the
session's `chatId` is null and the chat page once the first words made one; the
session publishes the chat before it selects it (`create(select: false)`), so
the seat is never over a chat other than the selected one. Selecting another
conversation closes it: a microphone open over a chat nobody is looking at is
the bug. A question still takes the composer's place, with the dock, smaller,
under it.

`Voiceprint` is a disc of paper holding a row of ink bars, and
`VoiceprintMotion` the four things they do: rise with the microphone, roll
while a reply is spoken, sway while a turn runs, lie flat while the microphone
is shut. Only the last two tick; listening repaints on the level alone, so a
quiet room draws nothing and a widget test of it settles. A dock that is
starting or working **never falls still**, so a test pumping one uses
`pumpUntil`.

**The word is there because motion cannot say `starting` or `failed`**, and a
failure's own text takes its place. What a state looks like is said once:
`hushed` on `VoiceViewState`, and `word` and `voiceColour` in `voice_look.dart`,
which the voiceprint and the Stop button both read. The bars are the edition's
one accent whoever is talking; what tells the two apart is how they move.

**Three buttons, one promise each**: Mute shuts the microphone, Stop shuts the
reply up and is dead unless one is being spoken, and Done goes back to typing,
which is the seat closing. Pausing is a flag beside the status rather than one
of its values, because a turn can be running and its reply spoken while the
microphone is shut. **It is the microphone and nothing else**, so the dock goes
on saying Thinking or Speaking under a mute, and Paused only where it would be
listening (`hushed`).

The way in is a waveform button left of the composer's send button, drawn
wherever the platform can listen; with nothing picked it leads to Settings >
Voice. `openVoice` is that rule, and `startVoiceChat` beside it is that button
on the new-chat screen and the assistant gesture's voice view, which **makes
nothing**: the first words create the chat. Both read `voiceReadyProvider`
themselves, which they can because which models are installed is read before the
app is built (`AppSession.start` seeds `InstalledVoiceModels`); asked lazily,
the first press would have offered settings to someone with both models. The
button gives the field its width back the moment there is a message in it.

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

`VoiceController` is the session: the chat it makes, mute, and the state the
dock draws. **How it talks with the chat is a `VoiceDialogue`** (`app/voice/`),
made by the style the user set (`VoiceStyle`, never read off which models are
picked). A style is one class, `TalkStyle`: its name, the model settings it
talks with (`slots`, which Settings > Voice draws), and the dialogue over them.
`_found` is its one answer to which models it needs: `ready`
(`voiceReadyProvider`) asks it of the settings as they change, `dialogue` of the
backend, which has the clients to run them. The dialogue is held before it opens, so ending a session that is still connecting lets its
microphone go at once:

- **`TurnsDialogue`**, taking turns. What is heard is `HostedChat.send(spoken:
  true)`, an ordinary turn, and the reply is read back out of the chat a
  sentence at a time. The microphone is open only while it is the user's turn.
- **`LiveDialogue`**, over a `LiveSession`: a voice that holds the
  conversation itself. `VoiceStyle.realtime` is a speech-to-speech model's,
  `VoiceStyle.conversation` one put together from a model that hears, a chat
  model and one that speaks (see "A live conversation" in
  `packages/entoli_core/lib/agent/llm/AGENTS.md`).

**A live conversation is still the chat's own messages.** The session reports
what came of the user's words, each time with those words as heard: `Answered`,
which `ChatRoom.exchange` lands as the user's spoken message and a reply with no
turn, and `HandedOff`, where the user's own words are sent as a spoken turn —
steering the one that is running where one is, or queued after it. **The
hand-off tool takes no words**, so nothing a model wrote is ever shown as the
user's. The voice
hears back at once, and when the turn ends it is told the reply (`liveReport`)
and says it; that summary is not logged, the reply being on screen.

**A permission or a question is answered aloud**, on screen still being the
other way. `VoicePrompts` (`app/voice/voice_prompts.dart`) holds what the work
waits on and puts it to the user through the voice one at a time, numbered; a
`VoicePrompt` is one of them, which words itself, names the answers it takes
(a permission's are the ones its banner offers) and gives the turn the one
chosen. The voice is told the call whole and says only what it is for, so it
can explain more when asked. It answers with `answer_prompt` (`PromptAnswered`),
and `hand_off` is refused until it has, the agent being stopped.

**What the user asks for after the work is queued, not steered.** `hand_off`
takes one flag, `later`, set where they asked for it once the work under way is
over; it is still never words, so nothing a model wrote is shown as the user's.
With a turn running the say is queued (`liveAgentQueued`) and waits in the tray
like any other. `send_now` (`SentNow`) moves the newest spoken say still queued
into the running turn, under the rule answers keep: only where the user has
spoken since the hand-off, and their words go nowhere else. A spoken say taken
back, removed or sent now on screen is told to the voice (`liveWaitingChanged`),
since it was the voice's to say what became of it.

**Only the user answers, and that is checked rather than asked of the model**:
what a call says reaches the voice and could talk it into agreeing. An answer
is taken only where the user has spoken since the voice fell silent after being
told of that prompt. So a prompt raised while the voice speaks is told once it
stops, and one answer never covers the next. What the words meant is the
voice's to judge. A question answered in the user's own words (`own_words`) gets
them as heard, never as the voice put them. The words of an answer go with a
hand-off right after it, so "no, open a pull request" both denies and steers.

**What is said while a turn runs goes with the next hand-off**, as
`Message.voiceContext`: a "yes", or words the voice asked to hear again, mean
nothing without what came before them. The projection puts it before the say,
and the chat shows it as a "Transcript context" activity after it. When an
exchange is kept as messages instead is the room's to decide, whether or not
the session is still open: see "A spoken exchange is the one reply no turn
makes" in `packages/entoli_core/lib/model/room/AGENTS.md`.

**What the agent says between its steps is told too** (`liveProgress`), each
time a tool call follows it, and the voice says it or stays silent. A step
with no words before it tells nothing, since each report costs a reply. What
comes while the voice speaks is held and told together, and dropped where the
turn ends first, its result saying it all. What the user types while the voice
is on is told the same way (`liveTyped`), so it knows what a result answers.
The voice is given this conversation and no other: what reaches further, the
agent's memory, is the agent's to look in when handed the question.

Whether the microphone stays open under the voice is the session's to say
(`canBeSpokenOver`): a realtime call cancels its own echo, the composed one
does not and shuts while it speaks, opening again while the agent works.

**A session can exist before the chat does.** One started from the new-chat
screen is over no chat, and makes it on the first words (`VoiceStage.chat`),
with the screen's draft — where it goes and the settings it is made under
(`newChatDraftProvider`) — whether opened from the composer's button, the Voice
Mode command or the assistant gesture. A session nobody spoke in leaves nothing
behind.

**`VoiceSeat` owns the session, and is the only thing that does.** A
`VoiceController` is a plain object the seat makes, starts and ends, once each;
it tells the seat what changed, and the seat publishes it. There is one session,
and it is the seat's: the device has one microphone, which only dictation also
takes. `Microphone` keeps every session that had it having let go of the
devices, and the next waits for all of them: the last may never have
opened while an earlier one is still closing. `BackgroundWork.listening` is a
flag rather than a count, so one ending late would drop the next one's hold.

**What ends a session says what becomes of its turn.** `close`, which is Done,
the user leaving the chat and the notification's Stop, leaves it running: its
reply is still worth reading, and the user only asked for the microphone back.
Another session taking its place (`giveWay`), as the assistant gesture does over
whatever is on screen, **interrupts it**: a turn that parks on an approval or a
question has nobody left to answer it, and it ran on with the "running a turn"
notification up and never ended. The chat offers to carry it on rather than
recording it as something the user stopped — see "Carrying on an interrupted
turn". Which of the two it is never depends on how fast a microphone closes, so
`startVoiceChat` opens the new session before it leaves the chat on screen.
The session is off before its turn is interrupted: that turn's end would
otherwise open the microphone again.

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
"What counts as being spoken to" in `packages/entoli_voice/lib/system-engines.md`.

What this costs is talking over a reply to interrupt it, which is now Stop:
in the dock the whole time, instant, and not a transcription anyone has to
trust.

**Silence is not the end of a turn.** The reply falls silent between "Let me
look." and what the tool found, and what there is to show then is the turn
still running (`VoiceStage.unspoken`), as it is for a session opened over a chat whose
turn is still going. Stop is the exception: pressed while a reply is spoken it
opens the microphone until the reply's next sentence, and what is heard
meanwhile aborts the turn.

Two arms are worth knowing. A turn that says nothing out loud — one that only
ran a command, or was aborted — never reports silence, so the status is put back
to `listening` when the turn ends rather than when the speaking does; without it
the microphone never opens again. And a session opens *shut*, then
`_holdMicrophone` opens it like any other transition: opening a capture and
closing it again is a real start and stop of the device and the system's own
indicator flashing for nothing.
