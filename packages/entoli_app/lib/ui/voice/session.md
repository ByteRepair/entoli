# The voice session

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

How the session talks with the chat — `VoiceStyle`, `TalkStyle`, the two
dialogues and what a live conversation tells it — is in `dialogue.md` beside
this file.
