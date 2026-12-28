# Compaction in detail

The pieces, the prompt, usage and the Total Context ceiling. Read it when
changing compaction.

`ConversationSummarizer` (`summarizer.dart`) is the summarizer: the
conversation as any turn would read it — attachments as bytes, thinking as
thinking — one user message over it (`compact_prompt.dart`'s template, the
merge rules riding in it), one reply cut by `summaryFrom`. It runs on the
chat's own model rather than the light default — the summary is only as good
as the context it had. `AgentBackend.compact` is its between-turns caller and
guards on `_running.any`: a session being rewritten underneath it is not one to
summarize. A failed summary is a `logFailure` line, like every background
call; the two callers differ in what they do with the failure.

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
that seemed never to run. An automatic one has no turn, so the reason is
`ChatViewState.compactFailure` — a `CompactionFailed`, which the chat draws in
red where the marker would have been, with a Retry that tries the compaction
again; see "A compact turn, and its divider" in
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
("Total Context" under Settings > LLMs, 400k default) is the most any chat is
let grow to: the window the threshold is a share of is the model's or it,
whichever is smaller, and it where the catalog does not know the model. A
share of a million-token window is a context no model reads well — 90% of
1M is 900k, and a chat that long has gone wrong well before. The context page
draws the same capped window, so its 90% mark is where compaction fires on a
model whose own window is the larger of the two; one whose window is smaller
can be compacted below that mark, the provider refusing a request that does not
fit (see "The turn compacts itself" below). The
summarizer is not held to it: its budget is half the model's real window where
that is known, since a bigger ask is fewer pieces. The share is 90% by default
(`defaultAutoCompactPercent`), which is what a 400k Total Context leaves room
for: the summary itself and the turn that follows still fit above it.

**A summary keeps the user's own recent words above it.** `userTailTokens`
(20k by default) is the budget the projection keeps the viewer's own recent
messages word for word in, above the summary turn and in the order they were
said — whole messages, newest first while they fit, and none at 0, which is
the summary standing for all of it. Codex does the same, and the reason is
that the user's own asks are what a summary is likeliest to hand back
re-worded. The summarizer reads them too, they being in the conversation it is
handed; the summary stays the last thing before what follows the cut. A
compaction inside a turn keeps them as the session worded them
(`BuiltinSession.mail`), so a reload of the marker words the same conversation.

**Old tool results may be elided on the way out.** `elideToolResults` with
`elideToolResultsKeep` (off by default, the last 3) is not the log's business:
the request sends every tool result but the newest N as a note that it was
dropped, the images one carried with it, so a long turn's old output stops
filling the context. `BuiltinAgent` applies it per step to the request it is
about to send (`_wire`) and measures the budget on the same elided
conversation, so the trigger, the context meter and the size a compaction
records all count what is actually sent. The session, the log and the summarizer
keep every result whole, so a change to the setting lands on the next step. An
`ask_user` result is the user's own words and is never elided.

**The turn compacts itself when the next request would cross the line.** A
chat's auto-compaction runs when a turn settles (`Compactions.ifFull`), which
left a turn that ran many steps to reach the provider over its window, the
request refused and the turn ended on the error. `BuiltinAgent` now measures
the request each step is about to send, at the top of the step once
`_sayWhatWasSaid` has put the step's results into the conversation: the
provider's `reported` count for the last reply, plus the estimate of what the
conversation has gained since it. The provider's count is exact and only the
delta is guessed. It fires at `ContextBudget.compactAt` — the share of the
window the settings name — or when the conversation plus the reply ceiling
(`LlmOutputLimit.tokens`) would leave the model's own window no room for the
reply, since a request under the threshold can still be refused for
`input + max_tokens > window`: on a 32k model the default 8,192 ceiling does so
before the mark. That window is the model's own, `ContextBudget.modelWindow`,
not the one total Context caps: no provider refuses a request over a ceiling
the app set itself, and measuring against it compacted a 1M model held to 400k
at half the budget. A model the catalog does not know falls back to Total
Context, having no other number. A ceiling past half the window fits beside no
conversation at all, so it is counted as half — otherwise every step would
compact. A provider that reported nothing is not compacted on a guess, the rule
`ifFull` keeps, and neither is a chat with auto-compact off.
`_noRoom` (instruction files that fill the model) stays ahead of it, a summary
being no help against what is sent whole every time.

On that, `_compactSession` asks the summarizer bound on the agent for a summary
of `session.conversation` and replaces the session with the system messages, the
recent user messages `userTailTokens` keeps word for word above the summary, and
the summary turn `summarizedTurnText` words — carrying the open task list, from
the turn's own `todos` or the chat's list from before it, as the projection
words one its summary swallowed, and only the list written before the cut. What
the turn had said leaves the conversation and stays on the log; the turn's own
part buffer is restarted, so the rest of the turn is a tail worded the way a
reload words the parts after the cut. A summarizer that fails leaves the
conversation as it was and says why on the chat — the same red divider an
automatic compaction's failure gets, from `CompactionEvent.failed` — and the
turn does not ask it again below that step, the request going out as it would
have.

**The marker lands inside the turn, and may cut inside the reply.** The agent
does not write the log: it yields a `CompactionEvent` with the summary and its
size, and `Turn._compacted` builds the marker — `upToMessageId` is the reply
being written, `coveredParts` counting the reply's parts the summary covered —
and writes it through the turn's own recorder, behind the parts it names, and
updates the chat it shows. Not through `ChatRepository.appendCompaction`, whose
re-thread resets the backend's session — the one the running turn is holding.
The divider is the one every marker gets, drawn where the cut fell: under the
message it names where the marker carries no `coveredParts` (a compaction taken
between turns), and inside the reply where it does — `Transcript.of` hands the
cut to `MessageRow.cut`, and `MessageLayout` draws the divider after the parts
it covered, so what the turn went on to say reads below it. Until the reply
writes past the cut the divider stands at the end of what it has said, the next
part landing below the bar as the reply grows. The projection keeps what the
cut left: `coveredParts` says how many of the boundary reply's parts are
summarized, the rest is read verbatim, so
what the turn continued with is what a reload rebuilds. `coveredEntries` is set
to where the summary turn now ends and the covered ids are not extended
mid-turn — the reply is still being written — so the next turn's `_syncSession`
sees a marker whose boundary its covered ids do not hold and refills the
session from the log, the marker included.

Between turns the marker lands through `ChatRepository.appendCompaction` —
`_rethread` with a `CompactionRecord`, the same append/reload/rebuild walk a
thread change takes, for a chat or a sub-agent alike, reached from the room
through `Rewrites.make`, which marks it in flight. The summarizer's
one-shot read is `_oneCompletion`, shared with `ask` and the memory extraction;
the one-shot call sites differ only in timeout and what an empty answer means.
