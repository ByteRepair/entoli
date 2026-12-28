# A live conversation in detail

The detail behind "A live conversation" in
`packages/entoli_core/lib/agent/llm/AGENTS.md` — the three sessions, `report`,
`remain_silent` and `live_prompt.dart`. Read it when changing a live voice
session.

`LiveSession` (`model/live_voice.dart`) is a voice that holds a conversation by
itself: it hears the user, answers aloud what it can, and hands the agent the
rest through a tool, `hand_off`, which **takes no words** — the agent is
given the user's own words, which the session reports with every outcome
(`Answered(heard, said)`, `HandedOff(id, heard)`); its one argument is
`later`, whether to queue them after the work under way. `answer_prompt` is the
same for a permission or a question the agent waits on, with the prompt's number
and the answer chosen (`PromptAnswered`), and `send_now` for what was handed off
for later (`SentNow`). Each is a `ToolCalled`, answered by `report(to:)`; where
a reply makes several calls, the first has the words. There
are three sessions, and nothing above them knows which.

- **`RealtimeSession`** is a speech-to-speech model (`SpeechToSpeechModel`,
  models.dev's audio in and audio out) over OpenAI's Realtime API: this end's
  WebRTC offer and the session's settings are posted as multipart to
  `/realtime/calls`, which answers 201 with its SDP, and everything but the
  audio is JSON on the `oai-events` channel. The service detects where an
  utterance ends and stops its reply where the user speaks over it. **An outcome
  waits for the transcripts of the utterances before it** (`HeardWords`, told of
  each on `input_audio_buffer.committed`), so it is never told apart from the
  words it answers, and outcomes are reported in order; a reply cut short
  answers nothing and its words join the next. `response.create` is refused
  while a reply is being made, so a report made then is spoken after
  `response.done` (`_owed`). **Conversing is opt-in per provider** (`converses`,
  false unless overridden): an audio chat model has the same modalities and
  takes no call, so OpenAI offers only ids naming realtime and Google only its
  `-live` ones. A reply asked for and refused leaves nothing to wait for
  (`_Reply.asked`), and an answer waits five seconds at most for words that
  never come.
- **`GeminiLiveSession`** is the same kind of model over Gemini's Live API,
  which `GeminiClient.converse` makes: one WebSocket of JSON
  (`BidiGenerateContent`, the key in the query, the one place that API takes
  it), the audio inside it as base64 samples both ways through `LiveAudio` — 16
  kHz up, 24 kHz down. The service writes down both sides itself, so there is no
  transcriber; its words for an utterance land in pieces, some after the call
  they led to, so a call is held until they have stopped coming for half a
  second, or for five where none come. A hand-off is answered at once with a
  `toolResponse`, and what came of the work is told later as
  `realtimeInput.text`, since a call left open holds the model silent. **A
  socket lasts about ten minutes**: the service sends a resumption handle
  (`sessionResumptionUpdate`), and on `goAway` or a drop the session opens the
  next socket under it (`GeminiLink`), each handle spent by the socket it opens
  so one that will not open ends the conversation. Its echo is the device's to
  cancel (`LiveAudio.cancelsEcho`), which the desktops do not, so there its
  microphone is shut while it speaks.
- **`ComposedSession`** puts one together from a `VoiceSession` and a chat
  model: an utterance is answered by one streamed completion with the tool,
  read out a sentence at a time. Slower to the first sound and flatter of
  voice, and it runs on the device's own engines. It does not cancel echo
  (`canBeSpokenOver` false), so its microphone is shut while it speaks.
  Nothing is asked of the model while a call is unanswered: a provider
  refuses a call left open. The chat model makes it (`ChatModel.converse`),
  the client being the registry's.

**Whether to speak is the voice's to decide.** Everything it is told comes
through `report`, which asks it for a reply, the agent's progress included; its
third tool, `remain_silent`, is how it says nothing. The session answers that
call itself and asks for no reply to it, which would have it speak, and reports
an `Answered` with nothing said, so the user's words do not join the next
answer's. Gemini goes on after any tool response unless it is marked
`scheduling: SILENT`, which not every Live model takes.

What the voice is told as it starts, as the agent works and as a turn ends is
`packages/entoli_core/lib/agent/live_prompt.dart`.
**The voice and the agent are one assistant to the user**: the voice hands off
by default, speaks of the work as its own, and never says it cannot do
something the agent has not tried. So no text it reads names the agent, the
tool's description and the reports included, since a voice repeats what it
reads.
