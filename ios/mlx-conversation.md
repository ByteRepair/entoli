# What a model holds between calls

The conversation an MLX model carries from one call to the next, its prompt
state on disk and how its thinking is split from the reply. See `mlx.md` for
MLX's catalog, runtime, channel, budget and build.

## What a model holds between calls

The app sends the whole conversation on every call, and an agent's turn is
many calls, each the last plus a tool's result. Read whole each time, the
agent's prompt is half a minute of a 4B model's time per step. So
`EntoliMLX` keeps, per model, a live `MLXLMCommon` `ChatSession` and the
messages it has taken in, its own reply included (`MlxConversation`): a call
whose messages are those and more, under the same tools, sends the session
only the new ones; anything else starts a session over the whole of it. A
reply comes back as the app recorded it, so it is matched by its text and
calls, not by the ids the app gave the calls. Measured on Qwen3.5 4B: 33s to
first output for a 9,033-token prompt, 0.8s for the next step's 20 new
tokens. Qwen3.5's recurrent layers cannot be trimmed, so a cache that holds
more than the next call shares is no use to it — which an agent's turn never
asks for, since it only ever extends what came before.

The held messages are cleared while a reply is generated, so one stopped
part-way leaves a session the next call does not carry on from. The prompt
cache hears the same (`LocalInstance.keepsUnfinished`, false here): a
generation that does not finish clears what it believed the model held, so
the next turn restores the longest kept prefix from disk rather than reading
the whole prompt again. llama.cpp's slot keeps what it read, so there the
record stands. The two system messages the agent sends are merged before they
cross (`mergeLeadingSystem`): Qwen3.5's template raises on a second.

The kept prompts are the llama.cpp ones: `PromptCache` saves after a call and
restores the longest saved prefix before, and the instance answers with
`save`/`restore` — `saveCache` and `loadPromptCacheSnapshot` — plus a
`<file>.json` beside the cache file naming the messages and tools it covers,
since a cache says nothing of which messages made it. Eviction takes that
record with the file.

The thinking is split from the reply by the model's own markers
(`reasoningConfig`), a one-message prompt rendered once per loaded model to
tell whether the template opens the thinking itself, as Qwen3.5's does — the
template's property, so not the whole conversation re-rendered every step.
Everything streams: thinking, reply text and each tool call as mlx-swift-lm
parses it.
