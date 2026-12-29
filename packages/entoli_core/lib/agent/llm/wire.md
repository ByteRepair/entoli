# Reaching a provider in detail

The detail behind "Reaching a provider" in
`packages/entoli_core/lib/agent/llm/AGENTS.md` — the two wire clients, each
host's quirks, thinking signatures and reasoning replay. Read it when changing a
client's request or response shape.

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
high (`reasoningEffortOf`). A tool call's id must be nine letters and digits,
so one another provider made earlier in the chat is sent as nine characters of
its hash (`callIdOf`), its result paired by the same rewrite.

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
