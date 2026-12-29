# The projection

See `AGENTS.md` for the section index.

## The projection

`replay` reads the log for the UI; `projectionOf` reads it for a provider, and
the two are what the log exists to make possible.

See `projection-wording.md` — splitting a turn back into one `LlmMessage` per
response, `responseId` and `ReasoningPart.signature`, what the model is shown
of a message, the room's mail ("The room's mail is worded per viewer too"), the
app's own notice, and what a compaction keeps of the user's own recent words.

## One accumulation

A turn is built up once: the agent emits events, `TurnRecorder.parts()` puts
them through the same class a room's `Turn` uses, and what the session sends is
`scaffolding + prefix + projectionOf(the turn's parts so far)` — so the live
turn, the reload, the regenerate and the KV prefix are one wording.

See `projection-accumulation.md` — the events-to-parts accumulation, why parity
is structural rather than tested, what it costs and its memoised `observation`,
the two things outside it (the system prompt and the resume nudge), fan-out
ordering, and what a new tool owes the turn.

See `projection-session.md` — the `resume` message nobody said, a result worded
once by `_toolResultText`, the shell's `cwd` note, a call whose result never
landed, the entry points (`_openTurn`, `resetSession`, `sendPrompt`,
`resumeTurn`), and what rebuilding a session costs.

## Compaction

The summary is a record of its own in `conv.jsonl`, and the marker is applied
by the projection and nowhere else.

See `projection-compaction.md` — the marker's record, where it is applied, a
marker taken inside a turn (`coveredParts`), anchored re-compaction and the
prompt, and reading an oversized span in pieces.
