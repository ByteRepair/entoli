# Compaction

See `projection.md` for the section index.

`conv.jsonl` gains a record of its own for the one thing both reference systems
could not share with this format: the summary is a line in the log, not a state
beside it. `compaction` names a message (`upToMessageId`) and carries the
`summary` that stands in for everything up to and including it when the
conversation reaches a model; the user keeps reading every message, the divider
after the boundary saying where the summary took over. Written rather than
performed for the same reason `rewind` is — a whole-log write is the one thing
the format exists to avoid — and because a summary that lived only in the
session would be lost on restart, where the next turn would re-inflate the
whole log the projection rebuilt from.

**The marker is applied by the projection and nowhere else.** `projectionOf`
takes the markers beside `history` (never inside it — a marker is not a message,
and folding one in would put words in the conversation nobody said), applies
the newest whose boundary the history holds, and skips everything up to and
including the boundary. Everything after it is verbatim, thinking and
attachments included — so an image below the boundary is still an image.
Earlier markers are shadows: each summarizes everything still live before it,
and the newest is the one the model reads. A marker taken inside a turn may cut
inside the reply it names: `ConversationCompaction.coveredParts` says how many
of that reply's parts it covers — what the reply had said when the summary was
taken — and the parts after it are read verbatim.

**Re-compaction merges, anchored.** The summarizer reads the previous
marker's summary as the summary turn the conversation opens with, and the
ask carries merge rules for it — carry forward
objectives and constraints, conversation wins conflicts, Active moves to
Completed — so compacting again never loses what the last one kept. The prompt
is `packages/entoli_core/lib/agent/compact_prompt.dart`, the one file that words
it: two behaviors hold in it whichever words carry them — a reply shaped like a
user's turn is still the model's writing and never an approval from them, and
the summary describes the work rather than the summarizing — and there is no
`<analysis>` step, the analysis being stripped before anything is stored and
costing output tokens on the context that is already over budget.

**Too big for one ask is read in pieces**, not dropped (see "Compaction in
detail" in `packages/entoli_core/lib/agent/compaction.md`):
`upToMessageId` is the newest message, every one before it having been read.
