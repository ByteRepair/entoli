# The summarizer

See "Compaction in detail" in `compaction.md` for what compaction is and how
its budget is measured.

`ConversationSummarizer` (`summarizer.dart`) is the summarizer: the
conversation as any turn would read it — attachments as bytes, thinking as
thinking — one user message over it (`compact_prompt.dart`'s template, the
merge rules riding in it), one reply cut by `summaryFrom`. It runs on the
chat's own model rather than the light default — the summary is only as good
as the context it had. `AgentBackend.compact` is its between-turns caller and
guards on `_running.any`: a session being rewritten underneath it is not one to
summarize. A failed summary is a `logFailure` line, like every background
call; the two callers differ in what they do with the failure.

## Too big for one ask is read in pieces, in order

Each ask has to fit the window with room for the summary (the model's window,
half). Where the messages after the newest marker do not, `SummaryPieces` (in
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
