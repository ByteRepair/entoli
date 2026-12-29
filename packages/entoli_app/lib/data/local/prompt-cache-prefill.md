# Local prompt cache prefill notes

See `AGENTS.md` and `prompt-cache.md` for how models run and what the cache
keeps.

## Prefilling the system prompt

The first turn of any chat pays for the whole system prompt at once — a couple
of thousand tokens of instructions and tool schemas, which on a phone's CPU is
minutes before a word is generated. Prefilling moves that wait off the first
chat: when a local model is the default and the On-device toggle is on, the
system prompt is warmed in the background so the server has its KV in a slot
before a chat asks.

**The split is what makes it cheap.** The system prompt used to open with the
conversation's workspace path, which is per-chat, so no two chats shared a
cacheable prefix. Moving the workspace to the end of the prompt bought most of
that back — the long body above it is the same text for every chat, and
llama.cpp's slot cache matches tokens, so it reused the head — but it left the
whole thing one message, and a message is what `promptPrefixKeys` hashes. Two chats
therefore agreed on no *key*, and the body the warm-up wrote to disk was filed
under a name no chat ever looked for: the live slot helped, the dump could not.

So the per-chat half is its own system message now. `systemPrompt` is the body
and nothing else; `turnPrompt` is the workspace, the credit line and whatever
an `@agent` added, sent after it. The warm-up sends the body alone
(`createLocalPrefill` in `core/platform/`), so its shortest key *is* every
chat's shortest key — the two hash the same message — and a chat reopened on a
cold server restores what the warm-up left rather than reading the body again.
The date rides on the user message rather than the prompt (`userTurnText`), so
the one value that changes every turn is never in the cached prefix.

What it costs is two system messages on the wire. `AnthropicClient` already
joined every system message into its one `system` parameter, so that provider
sees no change at all, and the OpenAI shape takes a list of messages with roles
on them. A chat template that assumed exactly one system message would be the
thing to watch; the bundled server renders each message under its own role.

**It is the on-device provider's own feature and touches no shared interface.**
`LocalPrefill` serves the model through `LocalEngine.serve` and reads the
prompt through `LocalInstance.generate` — the same two a real turn uses,
whichever runtime the engine has — and cancels the stream at the first token
that is not progress, by which point the prompt is read and held. Nothing on
`LlmClient`, `LlmProvider` or `AgentBackend` grew a method; a hosted provider
sees none of it. The one new port method is `BackgroundWork.prefilling`, which
is the foreground service, not a provider — and its notification is a visible
one rather than the silent hold turns and downloads keep, since the user set it
going and then left.

The warm-up prompt and tools are built from one `ToolOffer`, read the way a
turn reads its own, so the warmed prefix is the one those turns send — the
offer in `createLocalPrefill` is a top-level turn's defaults and has to stay
in step with `BuiltinAgent.offer`, or the cache warms a prefix nothing
reuses. The profile is in the prompt too: a chat with an unchanged
profile reuses it, and one after a profile edit reuses only the body above it
and reprocesses the profile in its tail, which is small and self-heals on that
first turn — so nothing rewarms on a profile change.

**A warm-up reads the disk before it reads the prompt.** The body is written to
disk by the mechanism `prompt-cache.md` describes, so the second launch has one
already: `LocalPrefill` serves the model, asks the cache's `PromptEntry.warm` for the body,
and — where that hits — is finished, having sent no prompt at all. It is why
`warm` answers `bool` where a turn ignores it; a turn sends its prompt either
way, and only this can be over before it starts. Without it the disk cache only
ever helped a chat, and the minutes came back at every launch.

**Stopping is the user's, and the work is this object's.** The notification's
Stop reaches `BackgroundWork.stopRequests` as `BackgroundJob.prefill` and
`LocalPrefill` is what subscribes — the button asks, the owner of the work acts,
the way a download's does and for the reason `TurnKeepAlive` does it in its own
constructor. It closes the request rather than only marking the run superseded:
a generation is noticed at the next chunk, and while a prompt is being read that
is however long the rest of it takes, which is the whole reason there is a Stop.

**A warm-up must not outlive the server it is warming**, and that invariant is
in `LocalPrefill` rather than at any of the places that stop one. Unload all is
the way it was first noticed; deleting a model is another, since `unpick` stops
everything; and a turn asking for a second model past `maxLocalModels` is a
third, which no button could have known about. What all three share is
`LocalEngine.running` losing the row — published *before* anything is stopped —
so `_whileServed` watches that and cancels. It arms before the serve and fires
only after the model has been seen running, because until the pool has published
the row "not in the list" is a warm-up that has not started rather than one
whose server has gone.
