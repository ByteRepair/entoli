# A compact turn, and its divider

The detail behind "A compact turn, and its divider" in `AGENTS.md` — the
`/compact` callback, the marker the turn leaves and the row a compaction that
does not land draws. Read it when changing compaction on screen.

## A compact turn, and its divider

`/compact` is a callback, not a prompt: the composer dresses for it (an
`auto_awesome` icon, and the send button named for what the callback does —
lighter than the shell's dressing, since nothing runs on the machine and no
model is asked), and the send's dispatch and why it queues behind a running
turn are in "Callbacks, and the wired skill" in
`packages/entoli_core/lib/model/goals.md`. The turn itself goes through the
room's machinery: prompt logged as said, empty reply, the status row saying
"Compacting the conversation" where a model's spinner would be, `turnEnd done`.
Its product is the marker, not a reply — and where no marker lands, the turn
ends `error` with the backend's reason on the reply, in an error part's red.

**The marker is a `ConversationSeparator`** — the same full-width divider the
Omada mode flips are — captioned "Compact Conversation", drawn
(`CompactionDivider`) where the cut fell: as a `CompactionRow` after the
boundary message where the marker carries no cut of it (a compaction taken
between turns), and as a `CompactionBlock` inside the reply where it cut one
still being written, so the parts the summary did not cover read below the bar
rather than above it. The caption is a button:
pressing it opens the summary in an `ActivityCard` drawer
(`CompactionRow.detailOf`), set
as prose (`DetailProse`) and drawn in `MarkdownMessageText`, the widget a
reply's text is encoded in — the same markdown, code blocks and link taps,
selectable there as a drawer's sections are. Inline, the summary read as a
reply and took the height of one; the divider says where the boundary is, and
the summary is a tap away. Auto-compact
leaves the same trace with no turn around it: unawaited after a settled turn,
and when the chat's model changes to one with a smaller window. Every
compaction passes `Compactions._compact`: `/compact`'s runs in its turn, whose
spinner row says "Compacting the conversation" (`RoomView.compactingStarted`);
any other holds the room's floor (`Floor.holdWhile`, `compacting`). The host also
holds it, unshown, while it decides whether to compact, so a say made then
waits without every settled turn flashing a compacting row. The compacting hold is
state of its own, `ChatViewState.compacting`, sent to paired devices on
`turnState`, never read
off the status line, which a turn may say anything on; with no turn running the
transcript ends in a `CompactingRow` while it is set. What is said meanwhile is
on the log and in the tray at once, its turn opening once the compaction is
done, a `/command` among them in the order it was sent; a trigger or another
chat's message waits for its own reply (`ChatRoom.sendAnswered`), not the next
turn's. A background report waits for it too, rather than sit unseen in the
schedule for a stop to drop. Edit, Regenerate and a failed reply's Retry are not
offered meanwhile (`MessageActions.busy`), as while a turn runs: one would
wait behind the queued says and then be refused.
A paired device's tap can still arrive, so `ChatRoom._mayRewrite` waits for
`Floor.free` and refuses, with a line in the log, where a queued say went
first; a say still being written when the compaction ends keeps the floor held
until it is scheduled, so `free` never completes ahead of it. A sub-agent
carried on under a compaction stops waiting once its parent's stop is held
for it (`ChatRoom.resumeAnswering`). A thread's step and delete, the Continue bar and a failed compaction's
Retry are held back the same way. Started under it, the turn would send the session sized against the old
window, and to a CLI program that is one stdin line.

**A compaction that does not land is drawn too**, because failing without a
word is the worst way it can fail: `ChatViewState.compactFailure` is a
`CompactionFailed` or a `CompactionRefused` with the reason, and the page
appends a `CompactionFailedRow` after the last message — a divider captioned
"Could not compact the conversation" in the error red, with the reason beneath
it in `ErrorMessageText` and, for one that failed, the same `RetryButton` a
failed reply offers. Retry tries the compaction again (`retryCompaction`),
wherever the threshold stands now — what it asked for once is not its to
refuse — throwing the old failure away first: a failed compaction is worth
nothing to keep, so it is not a thread to go back to. It is offered only while
no turn runs, as a reply's is, so a mid-turn failure shows the reason alone and
Retry arrives when the turn ends; a refusal — a retry that raced a turn
opening — has nothing to retry and is cleared as that turn ends. It is view
state, not a log record: a turn opening clears it, and so does a marker landing.
