# The model clients

## Reaching a provider

`LlmClient` has two wire implementations: `OpenAiClient` (`/chat/completions` —
and so also OpenRouter, Groq, Ollama Cloud, ollama, LM Studio, vLLM) and
`AnthropicClient` (`/messages`). Anthropic is not reachable through the first
one: its system prompt is a parameter rather than a message, tool results ride
inside user turns, and consecutive results have to be folded into one turn
because a turn holding N `tool_use` blocks must be answered by exactly one turn
holding all N results.

`OpenAiClient` has one flag that is not about the shape of the wire:
`returnProgress` asks for llama.cpp's `prompt_progress` frames, which arrive
while the prompt is still being read and become `LlmPromptProgress`. Off by
default and turned on only by `LlamaInstance`, because a hosted provider is
entitled to reject a body field it has never heard of and the strict ones do.
The frame arrives with `choices` empty, so it is read before the guard that
skips a frame with nothing in it — a detail worth knowing because moving that
read below the guard silently loses every one of them.

Thinking is handed back with the `signature` it arrived with. With thinking
enabled, Anthropic rejects a tool-use turn whose thinking was dropped, so
`LlmMessage` carries `reasoningSignature` and `ReasoningPart` carries
`signature` for no other reason — see "The projection". Enabling thinking also
pins the temperature at 1, so the two are never sent together.

Gemini's equivalent is on the tool call rather than the thinking (in
`GeminiClient`, an `OpenAiClient` subclass over its protected hooks): its OpenAI
shape puts `extra_content.google.thought_signature` on the first call of a
reply and answers 400 to a replay without it. `LlmToolCall.signature` and
`ToolCall.signature` carry it through the log for the same reason. A reply
with no signature at all — logged before they were kept, or made by another
model — goes to Gemini's host with LiteLLM's placeholder
`skip_thought_signature_validator` on its first call.

Mistral's host (`MistralClient`, over the same hooks) is the strictest: an
unknown field is a 422, so `stream_options` is never sent (its last frame
carries the usage unasked, `asksUsage`), a Gemini call's signature is not
replayed (`sendsCallSignatures`), and the effort is held to low, medium or
high (`reasoningEffortOf`). A
tool call's id must be nine letters and digits, so one another provider made
earlier in the chat is sent as nine characters of its hash (`callIdOf`), its
result paired by the same rewrite.

A model that thinks between tool calls is handed its earlier reasoning back
as text, on the assistant message it came with. DeepSeek's thinking mode
requires it: on a request carrying `tools`, the `reasoning_content` of every
earlier turn goes back (not only the current tool loop's), and the official API
answers 400 without it. Without `tools` it is ignored, so it is sent only
beside them. The projection already keeps `LlmMessage.reasoning` for every
reply, live and reloaded, so the encoder was the only thing missing.
`OpenAiClient.reasoningFieldOf` names the field per model and per whether the
request carries tools, and null sends nothing. The rule is the host's, so the
provider answers it, not the encoder. A strict host rejects a field it does not
know, so the field comes from something explicit and never from a model's name:

- **models.dev's `interleaved.field`**, which `ModelInfo.interleavedField`
  keeps (and the catalog cache writes back). `OpenAiCompatibleProvider` reads
  it, so DeepSeek's own endpoint, Z.ai and any hand-typed host models.dev
  describes get `reasoning_content`. OpenAI's models name no field, and
  `OpenAiProvider`'s client takes none. `reasoning_details` is OpenRouter's
  structured block list, not the text kept here, so it is not replayed.
- **Ollama, local and Cloud, by class.** Its compat layer reads earlier
  thinking from `reasoning` and silently drops `reasoning_content`. That is
  how a whole DeepSeek V4 Pro chat through Ollama Cloud ran each of its
  tool-calling steps without the reasoning of the ones before, with no error
  to say so. Both classes take `OllamaCompat`, which answers `reasoning` for
  every model beside tools, and the server's template decides what the model
  sees of it.

Its compat surface has no audio endpoints, so speech and transcription are
native `generateContent` calls in `GeminiClient` too — see "A provider's
models" in `packages/entoli_voice/lib/AGENTS.md`.

The provider classes behind these clients — `LlmProvider`, `providerOf`, the
preset list, the welcome tour, `checkKey` and the marks — are
`packages/entoli_core/lib/agent/llm/providers/AGENTS.md`.

**What a model can do is its type.** A provider `serve`s a model id as one
`Model` per thing it does
(`packages/entoli_core/lib/model/model_capability.dart`): a `ChatModel`, an
`ImageModel`, a `TranscriptionModel`, a `SynthesisModel`. `LlmProvider` serves
chat alone; `OpenAiCompatibleProvider` adds the other three over its client's
image and audio endpoints, as the model's catalog entry describes it, or all of
them for an id the catalog does not describe. `OnDeviceProvider` serves the
downloaded text models and the installed voice models, which the platform's
`Voice` runs. A model holds what runs it, so the provider says what exists and
never runs anything. The backend, the voice gates and the pickers resolve a pick
to the kind they need (`resolve<T>`), never asking the provider's or the
client's type; no transcription model is served where `ModelHost.cutsUtterances`
is false. A key can be left out and named as `apiKeyEnv` instead, which is how
one already exported stays out of the file. `LlmRegistry` builds a client per
provider and rebuilds it when the URL or key changes; a provider that lists no
models is asked, and one that cannot answer contributes nothing rather than
failing the whole list. The on-device server and Apple's model are providers
too, whose `client` is the pool or the channel — which is how "may not be
answering yet" arrives without the registry knowing there is such a thing. See
"Running a model on the device" in
`packages/entoli_app/lib/data/local/AGENTS.md`.

**The key is resolved in one order, by `resolveKeyFor`**: the key stored for the
provider id in the secret store, then `apiKeyEnv` in the environment. Only the
named variable ever leaves `settings.json`; the stored one lives in the secret
store — see "Secrets at rest" in `packages/entoli_app/lib/data/sync/AGENTS.md` —
and no `LlmProviderConfig` carries a key at all, so no write path has to strip
one. The resolved key is the client cache signature's third term, so an edited
stored key rebuilds the client the way an edited URL does.

**The client's TLS trust is the system's root store, with one fallback.** The
first handshake verifies against the OS's roots as the OS has them; where that
refusal is the certificate verification alone — a Windows machine whose root
store has never been refreshed past a root the provider now chains under, the
store a `dart:io` client never triggering the refresh schannel's own lookups do
(ollama.com's Google-signed chain is the case in point) — the same request runs
once more against the Mozilla set bundled as
`packages/entoli_app/assets/certs/cacert.pem`, and that client is the endpoint's
from then on. Everything else a handshake could die of keeps its own error, and
a chain neither set trusts fails as it would have. See
`packages/entoli_app/lib/data/tls.dart`.

A `RateLimitGate` is held per chat while any of its turns run
(`BuiltinBackend`'s `_ChatGates`) and shared by the parent `BuiltinAgent` and
every sub-agent it spawns: it bounds in-flight `LlmClient.stream` calls to
`BuiltinOptions.maxConcurrentLlmRequests` (4 default) through a `GatedLlmClient`
wrapper, and coordinates 429 backoff so a 75-vote fan-out doesn't
each-retry-into the same rate limit. When any one request gets a 429, the gate
sets a shared cooldown that every other in-flight or queued request honours;
backoff grows exponentially across successive 429 episodes (1s → 2s → 4s → … →
60s cap) and resets on any successful request. The gate is distinct from
`maxConcurrentSubAgents` (8), which bounds long-lived agent parallelism — one
sub-agent makes up to `stepLimit` calls. Null for agents built against a raw
client (tests), where the per-agent retry path governs.

## A live conversation

`LiveSession` (`model/live_voice.dart`) is a voice that holds a conversation
by itself, answering aloud what it can and handing the agent the rest through
`hand_off`, which takes no words; three sessions implement it —
`RealtimeSession`, `GeminiLiveSession` and `ComposedSession` — and nothing
above them knows which.

The three sessions, `report` and `remain_silent`, and `live_prompt.dart`:
`packages/entoli_core/lib/agent/llm/live.md` — read it when changing a live
voice session.

## Streaming transcription

A `StreamingTranscriptionModel` writes speech down as it is said, which is what
dictation uses wherever the provider has one: three listening sessions —
`GeminiTranscription`, `MistralTranscription` and `RealtimeTranscription` —
none of which answers.

The three, `ServiceTranscription` and the `context` words:
`packages/entoli_core/lib/agent/llm/transcription.md` — read it when changing
dictation.

## How long a reply may be

Settings > LLMs > Maximum response length is a number (8192 by default, at
least 1024) and a switch over it: off, every model writes to its own limit;
on, the number caps every reply. The backend puts the number, the switch and
the model's own limit beside each other once per turn as an `LlmOutputLimit`
on every request, which each client sends its own way.

The settings, what each client sends and what a high ceiling costs:
`packages/entoli_core/lib/agent/llm/reply-length.md` — read it when changing
the reply ceiling.

## How much of an allowance is spent

`LlmProvider.usage` answers what an account has spent, as `ProviderUsage`s
(`packages/entoli_core/lib/model/provider_usage.dart`): `UsageWindow`s, a
`used` of a `max` in the provider's own unit, and `CreditBalance`s, money with
no allowance behind it. The default is nothing; the Providers section in
Settings draws a line per entry, a bar under each window.

The six providers that answer, the two `RateLimitClient`s, why a pace is only
shown while it is true, and `LlmRegistry.usageOf`:
`packages/entoli_core/lib/agent/llm/allowances.md` — read it when changing
usage or allowances.

## Errors, and how long the UI waits

**An error names where it came from**: "Error: <name> <id>: <what it said>"
for a provider, the name the user gave it and its id; a connector its
`errorSource`, a paired device's failures their device. Failures are reported
as they happen (`ErrorEvent`, carrying whether it was retryable, and
`RetryEvent`), and the parent agent spends one attempt per request while
sub-agents keep four.

Who names an error, `ErrorEvent`/`RetryEvent` and the 429 path:
`packages/entoli_core/lib/agent/llm/errors.md` — read it when changing error
reporting or retries.
