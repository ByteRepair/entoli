# Voice mode, on screen

## Reading one message out

The row under a message has a speaker button, and it is **not voice mode**: no
microphone, no recognition model, nothing said back into the conversation. That
is `recognition` being null on `Voice.start` — a session with nothing to listen
with — rather than a second port, since what it does is the half of a session
that already existed.

`ReadAloud` owns it, and owns exactly one thing being read at a time. The
preview beside the voice picker in settings goes through the same notifier
under the id `preview`, so the two can never talk over each other and a second
copy of the model is never loaded to do it. Voice mode is the third thing that
can speak and is *not* under it, so `VoiceController.start` stops it first: a
message still being read out when the composer's circle is pressed would be a
second speech model in a second isolate, and two voices at once. Both buttons
that read something out go through `readAloud`, which is `toggle` plus the
snack bar its failure needs — the notifier has no `Scaffold` to say it in,
which is why it answers with a string. The session is let go the moment
the message has been read — a speech model is a hundred megabytes of a phone's
memory to hold for a button nobody may press again — and what says it has been
read is the session falling silent, since nothing above it can tell generating
from playing.

The button stays up while it reads, uncovered or not: stopping must not mean
going looking for the button that started it.

**What it reads is the answer**, `finalText`: the text after the turn's last
tool call, not the "let me look" narration between calls. Voice mode reads the
narration, and has to: it speaks as the reply streams, and which text is last
is not known until the turn ends.

## The dock

**Voice mode has no screen of its own.** The chat page stays as it is and
`VoiceDock` stands in the composer's place, so a turn is drawn once: the
conversation, its cards, approvals and the sub-agent strip are the chat page's,
whoever is speaking. What is said in a live conversation appears in the list as
it is captioned (`Chat.captions`; see "What was said aloud" in
`packages/entoli_core/lib/model/AGENTS.md`).

**`VoiceSeat` is the one seam.** It wraps whatever the page chose to answer the
chat with and puts the dock there instead while `voiceUpProvider` says voice mode
is up on that chat, so the page asks nothing about voice. The swap fades the new
one in and glides the height. The old one is gone at once: a composer that came
back while it was still fading would be one `GlobalKey` in two places.

**A question keeps its place, and the dock goes low under it.** The panel is how
a parked turn is answered, so it stands where it always does, and the dock
becomes one row beneath it: both at full height do not fit a phone held
sideways. An approval is `TurnSurface`'s, above the seat either way. So whatever
a turn waits on can be answered with voice mode up, and Done is always there.

The dock lies on the desk, being pressed rather than read. From the top:

- **`Voiceprint`**, a row of bars on a disc of `Paper`. It reports and nothing
  more. A frame of it is a repaint: the painter listens to the cycle and the
  level itself, so nothing is built or laid out for one. It is sized from the
  window's height, where a `LayoutBuilder` would put each frame in a layout pass.
- **The word**, because motion cannot say `Starting` or `Failed`, and under it
  what else there is to know: that speaking now steers the agent or cuts the
  reply, or why the session failed. The word is the voiceprint's semantics label.
- **Three keys, one promise each**: Mute shuts the microphone, Stop shuts the
  reply up and is dead unless one is being read out, Done goes back to typing.

**What a state looks like is said once**, in `VoiceLook.of`: its word, its hint,
its colour and its `BarMotion`. Every colour is a scheme role.

| State | Bars | Colour |
| --- | --- | --- |
| starting | rise one after another | `onSurfaceVariant` |
| listening | the microphone's level over a slow breath | `onSurface` |
| working | a wave travelling along them | `secondary` |
| speaking | the speaker's level, or a steady swell where it is not known | `primary` |
| muted, or waiting for Talk | short, flat and still | `outline` |
| failed | short, flat and still | `error` |

Muted is a look of listening alone: a turn that runs or a reply being read out is
the news, whichever way the microphone is. Nothing runs at all in the still
states, since a hushed microphone repainted sixty times a second to draw the same
frame is a wake lock being spent on nothing. In the others the voiceprint **never
falls still**, so a widget test cannot `pumpAndSettle` with the dock up and
reaches for `pumpUntil`.

Muting is a *release* rather than a stream left running and thrown away: the
device stops recording, which is what the system's own microphone indicator will
say either way. It is a flag beside the status rather than one of its values,
because a turn can be running and its reply being read out while the microphone
is shut. Starting a session clears it. **It is the microphone and nothing else**:
a reply being read out goes on, and the key that stops it is the one beside it.
See "Mute is the microphone and nothing else".

The way in is a circle left of the composer's send button, drawn wherever the
platform can listen rather than only where models are installed — with none
picked it leads to the settings that pick them, which is a better answer than a
button nobody can find. `openVoice` is that rule for the open chat, and
`startVoiceChat` beside it for the new-chat screen's circle and the assistant
gesture's voice view, which goes to that screen first. Either closes what covers
the chat pane, since that is where the dock stands. Both read
`voiceReadyProvider` themselves, which they can because **which models are installed is read before
the app is built** — `AppSession.start` scans for them and seeds
`InstalledVoiceModels` with what it found, the bargain `promptLibraryProvider`
already makes and for the reason it makes it. Asked lazily it is a disk scan
that answers "none" until it finishes, and a button's callback reads rather than
watches, so the first press would have offered settings to someone who has both
models however long the app had been open. That was first fixed by making it
the caller's problem — a `ready` parameter, and two comments saying it had to be
watched and not read — which is a contract every next way in has to be told
about, and is silently wrong when it is not. **It gives the field its width back the moment there is
a message in it**: something typed is something to send rather than to say. That
is an `AnimatedSize` around the button and nothing else — the row is laid out
again on every frame of it, and the `Expanded` field takes whatever it gives up.

## Where voice mode is

**There is one `VoiceController`, for the app**, because there is one microphone
and one worker isolate (`packages/entoli_core/lib/model/voice.dart`). Its state
says which chat it is in: `chatId`, null for the new-chat screen.

**It lasts while its chat is the one in the chat pane, and ends when that
changes**: another chat or project picked, the chat deleted, or a new-chat screen
moved to a project whose device is not this one. Starting it elsewhere ends it
where it was. It listens to the selection for this rather than counting on the
dock's own life, since the pane is rebuilt as the first word makes a chat and as
a window is resized across `navBreakpoint`. A page pushed over the chat does not
end it, as it did not when it had a screen: the app's root listens to the
controller, because riverpod pauses a provider only covered widgets watch, and
the session would go on with nobody reading the replies.

**Its turn goes on**, as a typed one does. What it asks is in the chat, where the
sidebar shows it waiting, so there is nothing to interrupt.

`stop` is Done, the notification's Stop and all of the above. The dock goes at
once and the device when it lets go, which the next session waits for. A session
that *failed* keeps its dock, with the reason, until Done.

Reading a message out shares the device too. `ReadAloud` gives way for as long
as a session runs and says so when asked, since the buttons for it are on screen
under the dock.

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
`VoiceViewState.pushToTalk` and not a fourth key, and `paused` carries the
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
being arranged: every session opens shut and the state written next is what asks.

Pressing it stops the reply without waiting for it to be quiet, and the press
does not wait either: stopping speech is a platform call of its own, and the
whole reason the button is on pointer-down is that the first half second is the
half nobody hears.

## Two ways to hold a session

`VoiceController` is what every session is: the chat it speaks into and makes on
the first word, the foreground hold, mute and Touch to speak, and the one place
the state is written. How it is held is a `VoiceDialogue` (`packages/entoli_app/lib/app/voice/`),
which reaches its session through `VoiceStage` alone. With every state write the
controller asks it `hearsDuring` the status and opens or shuts the microphone by
the answer, Mute and Talk coming before it. "Taking turns" below is the
cascade's, but for the chat, which is both's.

Which one is `VoicePlan.of` (`providers.dart`), decided once as a session starts
from what the picks resolve to, and by the settings page to say which it would
be. Nothing after it asks again:

| What resolves | Plan | Dialogue | Engine |
| --- | --- | --- | --- |
| a speech-to-speech model | `SpeechToSpeechPlan` | `LiveDialogue` | `RealtimeSession` |
| else a conversation, a recognition and a speech model | `ConversationPlan` | `LiveDialogue` | `SpokenChatSession` |
| else a recognition and a speech model | `TurnsPlan` | `CascadeDialogue` | none |

No conversation model picked is the last row, not a model chosen for the user:
a live conversation sends everything said to another model beside the agent.

## A live conversation

A `LiveSession` is whatever plays the voice's part, its devices included, and
`LiveDialogue` is the one place it and the chat meet. Neither it nor anything
below learns which engine it has: what differs between them is a member of
`LiveSession`, like `canBeSpokenOver`. The engines are in "The two live engines"
in `packages/entoli_core/lib/agent/llm/AGENTS.md`. The
model talks with the user by itself and hands anything that is work to the
chat's agent, whose turn it does not wait on.

- **`LiveHandOffs`**: a `hand_off` is a say in the chat, marked `relayed` (see
  "What was said aloud" in `packages/entoli_core/lib/model/AGENTS.md`), which by
  the room's own rule starts a turn or steers the one running. The one that
  started it is answered when the turn ends; one that joins is answered at once,
  as passed on, since a model left waiting on a call says nothing.
- **`LiveReports`** tells the model what the agent does. **What is an answer is
  where it stands, never what it says**: text a tool call follows is narration,
  gathered for a few seconds and told as progress; what stands after the last
  call when the turn ends is the answer. An approval or a question is told as it
  parks, as something to answer on screen: the banner is the same one, and
  nothing spoken answers it. `AgentReport` is every wording, and bounds what the
  agent wrote by keeping both ends.
- **`LiveCaptions`** puts both sides' words in the chat, shown as they are said
  (`showCaption`) and kept once they have been (`keepCaption`). A greeting alone
  makes no chat.

**Something typed meanwhile takes a spoken answer's place.** The hand-off is
answered with that, and what the turn comes to is told but not asked to be said.
Typed is a user's say with no sender that was not spoken.

The model is told how to be the assistant's voice by `live-voice.md`, a prompt
asset, and where it is by `LiveBriefing`: the title, the project, the top of the
workspace and the last few turns, all bounded.

The status is `speaking` while a reply plays, `thinking` while the agent works
and nothing is said, and `listening` otherwise. The microphone is open in all of
them unless muted, but for `speaking` where the session cannot be spoken over: it
would hear itself. Speaking over a reply cuts it and leaves the agent's turn
running. A call that ends by itself is `failed`, with its reason.

## Taking turns

**What is said is marked as said**, `Message.spoken` on the log, and the
projection adds `spokenNote` to it: the reply will be heard, so code, paths and
URLs go in backticks and are named in words. That is what makes `speakable`
dropping them leave a sentence behind. A note on the turn rather than a voice
system prompt, since a prompt that changed between typed and spoken turns of
one chat would miss the provider's prompt cache at every switch. An edit of a
spoken say is typed, and is not marked.

**A session can exist before the chat does.** One started from the new-chat
screen has nothing to speak into; `VoiceController` makes the chat on the first
word it hears, under the settings that screen holds (`newChatMetaProvider`), and
speaks into it from there. That is the same rule the composer keeps — a chat
exists because something is in it — so a session nobody spoke in leaves nothing
behind, and there is no delete-if-empty anywhere to clean up after one.

Making the chat selects it, so the pane goes from the new-chat screen to the
chat's page with the session up. `_speakInto` moves the session over, closing
the old subscription before opening the new one, and the close is load-bearing
rather than tidy: `ref.listen` hands the element a subscription to *dispose*,
not to re-point, so one left open goes on reading the previous chat's replies
out into this session.

**One chat per session, however fast the words come.** The microphone is open
for as long as the chat is being written down, so a second utterance arrives to
find `_chatId` still null; `_creating` holds the one in flight so the second
waits for it rather than making a chat of its own for its words to be lost in.

And what was heard is said **even if the session stops while it is being
written**. Those words were spoken while it was on, and dropping them there
would leave the empty chat this whole path exists not to make.

**The microphone is open only when it is the user's turn to speak** — not while
a turn runs, not while the reply is read out. `CascadeDialogue.hearsDuring` is
the whole of the rule and the controller's `_show` the only thing that acts on
it, with every state write, so turn-taking is a consequence of the status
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
`_show` opens it like any other transition: opening a capture and
closing it again is a real start and stop of the device and the system's own
indicator flashing for nothing.
