# The model clients

## Reaching a provider

`LlmClient` has two wire implementations: `OpenAiClient` for OpenAI-compatible
hosts and `AnthropicClient` for `/messages`, each with its own request and
response shape.

The two clients, each host's quirks, thinking and call signatures and reasoning
replay: `packages/entoli_core/lib/agent/llm/wire.md` — read it when changing a
client's request or response shape.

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
store — see "Secrets at rest" in `packages/entoli_app/lib/data/sync/storage.md` —
and no `LlmProviderConfig` carries a key at all, so no write path has to strip
one. The resolved key is the client cache signature's third term, so an edited
stored key rebuilds the client the way an edited URL does.

**The client's TLS trust is the system's root store, with one fallback.** The
first handshake verifies against the OS's roots as the OS has them; on Windows,
where that refusal is the certificate verification alone — its root store never
refreshed past a root the provider now chains under, the store a `dart:io`
client never triggering the refresh schannel's own lookups do (ollama.com's
Google-signed chain is the case in point) — the same request runs once more
against the Mozilla set bundled as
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
