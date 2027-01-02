# A provider's models

Either half can be a configured provider's model instead: a transcription
model (`/audio/transcriptions`) or a speech model (`/audio/speech`), OpenAI's
shape, which Groq, Ollama and the rest copied. models.dev says which models
these are by their modalities — audio in and text out with no text in, or text
in and audio out with no text out — and `ModelInfo.transcribes`/`speaks` read
exactly that, so a chat model that also hears is not offered. models.dev's own
`openai` entry lists neither whisper-1 nor tts-1; "Add model" has a kind for
each.

A pick is a provider id beside the model id it always was, `localProviderId`
being the on-device provider, as every picker already names it —
`voiceRecognitionProviderId`, `voiceSpeechProviderId`. A pick resolves to a
`TranscriptionModel` or a `SynthesisModel` (see "What a model can do is its
type" in `packages/entoli_core/lib/agent/llm/AGENTS.md`): `OnDeviceProvider`
serves the installed voice models as those, beside the downloaded text models,
and an OpenAI-shaped provider serves its audio models. The picker is the same
`ModelCatalogPage` every model is picked on, offering what each provider serves;
the downloads themselves are Settings > On-device's, beside the text models.
Every provider is in one list, `modelProvidersProvider`: the readiness gates and
pickers resolve picks against it as it changes, and the backend's registry runs
models from the same list.

**The port knows no HTTP.** `Voice.start` takes a `Hearing`, a
`Speaking` or both, each a model on the device or a provider's call (`Transcribe`,
`Synthesize`), which the resolved model hands over; `runnableModels` resolves the
settings through the backend's registry, so a provider's call runs over its
cached client. A provider's
speaker is `RemoteSpeaker`: a request per sentence, one at a time — so they
play in order, and a long reply is not a burst into a rate limit — through
the play queue `SherpaSpeaker` shares (`PlayingSpeaker`). A sentence refused
with a retryable `LlmException` (a 429 from a free tier's per-minute quota,
most often) waits and is asked again, for about a minute, rather than counting
as lost: three losses in a row are the engine broken, which cuts off the clip
playing and ends a read aloud mid-sentence. A provider's listener
is `WorkerListener` over sherpa's worker with no model: Silero still cuts the microphone into
utterances on the device, the worker hands each back as a WAV, and it is
judged by the gate *when it ends*
— a sentence the gate would refuse is not paid for, and the room measured
while the request is out is not the room it was said in. That needs sherpa, so
iOS (`hasModelCatalog` false) can speak through a provider but not
listen through one.

**Google answers neither endpoint.** Its OpenAI-compatible surface has no
`/audio/speech` or `/audio/transcriptions` (both 404), so `GeminiClient`
calls native `generateContent` for both: speech asks for the `AUDIO` modality
and wraps the raw 16-bit PCM it returns as a WAV, its rate read off the MIME
type. Some models answer with a WAV of their own, whose samples alone are taken
(`samplesOf`). Transcription sends the WAV inline with an instruction to write
it down. What listens is not what models.dev says transcribes either — its one
audio-to-text Gemini is a Live API translator, which a request cannot reach —
so `GoogleProvider` offers its Gemini text models for listening, which hear
audio in an ordinary request, and nothing Live.
