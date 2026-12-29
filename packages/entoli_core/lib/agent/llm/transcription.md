# Streaming transcription in detail

The detail behind "Streaming transcription" in
`packages/entoli_core/lib/agent/llm/AGENTS.md` — the three listening sessions,
`ServiceTranscription` and `vocabularyOf`. Read it when changing dictation.

A `StreamingTranscriptionModel` writes speech down as it is said, which is what
dictation uses wherever the provider has one (`streamingTranscriptionModel`).
Its `ListeningSession` is the half of a `VoiceSession` that listens:
`VoiceHearing` is the utterance so far, each in place of the last, and
`VoiceHeard` what it came to. None of them answers, and each is a model and a
session of its own rather than the live conversation's.

- **`GeminiTranscription`** is the Live API with text for its only modality. It
  cuts the speech into utterances itself, and ends a socket after ten minutes:
  on `goAway` the next is opened under it, the last one's words still heard.
- **`MistralTranscription`** is a socket per press, opened with a token from
  `/client/sessions` in the subprotocol, since the core's sockets carry no
  header. The two share `SocketTranscription`, and how each is spoken to is its
  `LiveSocket`.
- **`RealtimeTranscription`** is an OpenAI call made with a client secret,
  which is how `/realtime/calls` is documented to take a transcription. It and
  Mistral's are one utterance until the microphone shuts.

When the microphone is open and how the session ends is the same for all three,
in `ServiceTranscription`. It is handed over before it is opened
(`StreamingSession.open`), so one given up on while the service takes its time
lets the microphone go at once.

**What is written before the speech goes with it** (`context`), here and with a
recording: a prompt to OpenAI's shape, a text beside the audio to Gemini, and
to what takes only terms, Gemini's Live API and Mistral, its longer words
(`vocabularyOf`).
