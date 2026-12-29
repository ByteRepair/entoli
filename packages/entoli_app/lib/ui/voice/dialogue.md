# The dialogue over the chat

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

The session itself — a session before the chat it makes, `VoiceSeat`, what ends
a session, one chat per session and the microphone's turn-taking — is in
`session.md` beside this file.
