# Compaction in detail

The pieces, the prompt, usage and the Total Context ceiling. Read it when
changing compaction.

`AgentBackend.compact` is the summarizer: the conversation projected the way
any turn would read it — attachments as bytes, thinking as thinking — one user
message over it (`compact_prompt.dart`'s template, the merge rules riding in
it), one reply cut by `summaryFrom`. It runs on the chat's own model rather
than the light default — the summary is only as good as the context it had —
and guards on `_running.any`: a session being rewritten underneath it is not
one to summarize. Null with a `logFailure` line, like every background call.

**Too big for one ask is read in pieces, in order.** Each ask has to fit
the window with room for the summary (the model's window, half). Where the
messages after the newest marker do not, `SummaryPieces` (in
`compact_prompt.dart`) cuts them into pieces that do, and each piece is asked
opening with the summary so far — the first with the marker's own, as
the projection words it — so the last summary has read every message and the
marker ends at the newest. A piece is whole steps: a user turn, or one response
with its tool results, since a call parted from its result is a request a
provider refuses. A step too big for an ask alone is a piece of its own and
keeps the start and end of its longest texts (a call's string arguments cut in
place, their keys kept) with `CompactPrompt.cutNote` where the middle was, so
the summarizer knows something is missing. The summary turn is the one carrier
of the summary so far — the request's merge rules point at it rather than repeat
it — and, a user turn, it is also what a piece opening on a reply needs first.
The cost is the size of what is new since the last marker, read once, plus the
summary so far per piece.

This replaced a ladder that dropped the oldest half and asked again: it never
split a message, so one agent turn over budget failed however often it
halved, and a ladder that landed kept a marker at the newest message over a
half nothing had read. A piece the summarizer errors on or answers empty is
asked once more as the same piece; a second failure records nothing.

**A compaction that lands nothing says why, on screen and in the log.**
`compact` answers a `CompactOutcome`: `Compacted` with the marker, or
`NotCompacted` with a sentence for the user — a turn running, no model,
nothing to read, a step that could not be cut to fit (with the budget), a
summarizer that said nothing or failed, prefixed with the part where it did. The
manual turn ends as `error` with "The conversation could not be compacted." and
the reason on its reply, since a `done` with nothing after it is the compact
that seemed never to run. An automatic one has
no turn, so the reason is `ChatViewState.compactFailure`, which the chat draws
as a divider with the reason in red where the marker would have been; see "A
compact turn, and its divider" in
`packages/entoli_core/lib/view/chat/AGENTS.md`.

**Usage is parsed, not estimated, where the provider says anything.**
`LlmUsage` rides `LlmCompletion` — Anthropic's `message_start` and
`message_delta` usage objects, OpenAI's final-chunk `usage` (asked for with
`stream_options.include_usage`, without which OpenAI proper sends no usage
at all) — and the agent reports it through `onUsage`, which `usageFor`
answers from. A provider that reports nothing reports nothing, and the
estimate (`length/4`, in `compact_prompt.dart`) is the summarizer's own
budget, not the threshold's — compacting on a guess is not the trigger's
business. The window is the last reply's model's: the preferred LLM of the agent
that wrote it where one can run — a sub-agent's, or an Omada member's — else
the chat's model's, and both auto-compaction and the summarizer use that agent
(an explicit `/compact` uses the room's lead). `contextWindowProvider` resolves
the chat's choice from its meta the way a turn does (`chatModelOf`), or the
agent's preferred LLM where one can run, and asks `contextWindowOf` for the
catalog's number among the endpoints a turn would reach, so it is there before
any turn after a restart and follows a model change.

**Total Context is a ceiling, not only a guess.** `AppSettings.totalContext`
("Total Context" under Settings > LLMs, 256k default) is the most any chat is
let grow to: the window the threshold is a share of is the model's or it,
whichever is smaller, and it where the catalog does not know the model. A
share of a million-token window is a context no model reads well — 80% of
1M is 838k, and a chat that long has gone wrong well before. The context page
draws the same capped window, so its 80% mark is where compaction fires. The
summarizer is not held to it: its budget is half the model's real window where
that is known, since a bigger ask is fewer pieces.

The marker lands through `ChatRepository.appendCompaction` — `_rethread` with a
`CompactionRecord`, the same append/reload/rebuild walk a thread change takes,
for a chat or a sub-agent alike, reached from the room through
`Rewrites.make`, which marks it in flight. The summarizer's
one-shot read is `_oneCompletion`, shared with `ask` and the memory extraction;
the one-shot call sites differ only in timeout and what an empty answer means.
