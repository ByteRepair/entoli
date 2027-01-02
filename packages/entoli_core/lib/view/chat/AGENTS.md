# The conversation on screen

What the page draws is a fact about the room; the room itself — its turns,
its schedule, Omada's routing, retry rounds — is
`packages/entoli_core/lib/model/room/AGENTS.md`.


## Thinking and tool runs

A turn is not just a reply: the model thinks, runs tools, thinks again. Each of
those is a part of the assistant message and the chat draws it as a frameless
label above the bubble, in the order it happened, with the detail behind a
bottom drawer. The bubble holds only what the model said.

**Only the prompt is a bubble.** A reply is drawn full width with nothing tinted
behind it — it is the page rather than something said to one side of it — and a
prompt keeps its container, capped at four fifths of the line and pushed right.
That cap reads the constraints it is given rather than the window, since the
conversation is a centred column on a monitor and the window is no longer what
the message has to fit in. Which of the two a role gets is the null in the
`(name, bg)` switch, so there is one place that decides.

**It has no name over it either**, which is the other null in that same pair.
Nothing else in a conversation is drawn full width and unbubbled, so
"Assistant" over every reply was the layout said a second time, once per turn,
all the way down the page. The other three keep theirs: a name is what makes a
prompt something said and a tool run something reported, and neither of those
is the page.

**The spinner says what it is waiting for.** A spinner on its own cannot be told
apart from a hang, and against a model running on the device that wait is
minutes rather than seconds — so `StatusEvent` carries a line for the row it
sits on and `ChatViewState.status` holds the latest. It is one row, so the last
thing said replaces the one before it, and trouble wins it outright: a
`RetryEvent` beside "Thinking" would be the turn claiming to be fine while it is
not. The wording is the agent loop's rather than this layer's, because what is
worth saying differs per provider and per tool and only the loop knows which it
is waiting on. Against a local model it is a real percentage — see
`LlmPromptProgress`, and "How much context" in
`packages/entoli_app/lib/data/local/AGENTS.md`; against everything else it is
"Thinking" until the first token, which is the whole of what is knowable there.

While a reply is still being written it ends in a `StreamingCaret`, which is
the other half of what the spinner does — the spinner answers for a turn that
has said nothing yet, the caret for one that has. The status goes when the caret
arrives, for the same reason: two things saying the turn is alive is one too
many. It goes on the last text part
**only when that part is the last part of the message**: text with a tool call
under it stopped arriving before the call started, so a caret left there points
at nothing while the label below is what is actually busy. It is a `WidgetSpan`
so that it sits after the last word rather than under the paragraph.

**A running tool label carries its own spinner** where the message has already
said something, since the spinner below the message is gated on `!hasText` and
a turn that says "Let me check that" before calling `bash` has text. A run's
label's `Run.going` is true only for the live label of a waiting turn that
has text, so the two spinners never double up: the message-level spinner handles
the no-text-yet case, the label-level spinner handles the has-text case.

**Never both**, and that is one decision in `_rows` rather than two that happen
to agree. Asked separately they did not: the spinner's question was
`Message.hasText`, which trims, so a turn whose first flush was a blank line had
said nothing by that test while its last part was already a `TextPart` — a
spinner and a caret at once. `liveAt` is the same consolidation a level down,
since "the part this turn is working on" was being spelled out for the caret and
again, with a clause on the end, for a thinking block's `Run.going`.

`durationMs` is what the label reads ("Thought for 12 seconds") and is null
while the block is still being written — which is also how the UI knows to say
"Thinking…", and how the controller finds the block a delta or a close belongs
to. It searches for that open block rather than assuming it is the last part: a
provider that interleaves parts can start a tool between a block's deltas and
the event closing it, and assuming the last part wrote the thinking twice. A
block that was never timed — an older conversation, an aborted turn — is still
worth opening, so it reads "View thinking". `ReasoningEnd` carries the whole
text as well as the duration, so a provider that streams no deltas still fills
the block.

`ReasoningPart` is not a `TextPart`, so `plainText` leaves it out: a rewound
session is seeded with what was said, never with what was thought.

A tool call and the result answering it are one label. The parts stay separate
in `conv.jsonl` (they arrive at different times) and the UI pairs them by
`callID`; a result whose call is gone draws its own.

**A running command's output streams under its label.** While a `bash` call
(or the user's own `!` command) is printing, the tail of what it has printed
is a block in the trailing state, under the spinner row — the block is only
the output, the spinner the turn already carries being the whole of the
running indication, two of them being one too many. It is `ShellOutputEvent`
turn-scoped view state like the spinner, keyed by the reply rather than drawn
on the last message, since a message said while the command runs becomes the
last one: gone the moment the pair completes
(the label's drawer is what a finished command's output is behind) or the turn
ends, and never written to `conv.jsonl`. What a `!` bubble draws once its turn
is over is the ordinary `ShellRunBubble`, which is why the block does not
hand anything over — the part lands and the reply is no longer empty.

The labels themselves — the run of two or more that folds behind one centered
toggle, a label's type, a thought's tail streaming under its label, the drawer
a label opens and what streams into it, and a `task` drawer's sub-agent
transcript — are drawn by the widgets in
`packages/entoli_core/lib/view/chat/activity/`. See
`packages/entoli_core/lib/view/chat/activity/AGENTS.md` — "The activity labels,
and their drawers". Read it for `ActivityGroup` and what `important` keeps
visible, `ActivityLabel`, `ActivityCard`, `ActivitySource` and the
`ScrollFollow` a live drawer keeps to the end with.

What a reply is set as, and the list that scrolls the conversation, are in
`packages/entoli_core/lib/view/chat/widgets/AGENTS.md` — read it for "How a
reply is set", "Formulas", "Code blocks" and "The scrolling list".

Selecting a reply and copying it is in
`packages/entoli_core/lib/view/chat/selection.md` — read it for the selection
area, the copy formats and the clipboard channel, and the message's action
row.

### A compact turn, and its divider

`/compact` is a callback, not a prompt: the composer dresses for it and the
turn goes through the room's machinery — prompt logged as said, empty reply,
"Compacting the conversation" where a model's spinner would be — its product
the marker where the cut fell, or, where none lands, the turn ending `error`
with the reason on the reply.

See `packages/entoli_core/lib/view/chat/compaction.md` — "A compact turn, and
its divider". Read it for the send's dispatch and why it queues behind a
running turn ("Callbacks, and the wired skill" in
`packages/entoli_core/lib/model/goals.md`), the marker as a
`ConversationSeparator` (`CompactionDivider`, `CompactionRow`,
`CompactionBlock`) with the summary behind its caption, auto-compact, and a
compaction that does not land (`compactFailure`, `CompactionFailedRow` and its
`RetryButton`).


## The plan, on screen

A `present_plan` call draws the plan it put to the user as a card
(`PlanCardView`, kind `entoli.plan`), snapshotted from `PLAN.md` when the call
started, and the bar carries a checklist button beside the running-turn
spinner that opens `PlanPage` for the plan as it stands now.

See `packages/entoli_core/lib/view/chat/plan.md` — "The plan, on screen". Read
it for `ToolCall.card` and `PresentPlanActivity`, `PlanPage` (`plan_page.dart`)
and `PlanTaskList`, `planProvider` and `planRevision`, a mirrored chat's plan,
and the state shown where the plan is not active.
