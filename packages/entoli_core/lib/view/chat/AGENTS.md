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

A run of two or more non-important activities collapses behind a single centered
"Expand activities" toggle (`ActivityGroup`), default collapsed; the run
unfolds beneath it and folds away the way a workspace folder does (`Unfold`),
its chevron turning over. What is
important and so stays visible, breaking a run, is what an activity's
`important` says — an artifact or skill card, an `ask_user` question, the plan
put to the user, a permission answered, an instruction read (the first reach of
an `AGENTS.md`, rare by construction, once per file), the thinking block being
written — and, for every kind, a run that failed and the call the live turn is
on. Text, errors and files are not labels and break a run too. A lone label is
left where it is — a toggle for one label is noise. The decision is per-part in
`_rows` (buffer into a pending run, flush at any break), and the length check
lives at flush time so a run is never half-collapsed. State is per-run and
in-memory: `ValueKey`ed on the run's first part index so a per-delta rebuild
keeps the same expanded/collapsed state, but a reload starts collapsed the way
every fresh view does.

**A label is muted, not small.** Body-sized type in `onSurfaceVariant` — or
`Edition.warning` when it warns and `colorScheme.error` when it failed — no
weight, a 16pt icon and a faint chevron saying it opens, on a 34dp row: the
12pt label tier on a compact button read as squeezed against the reply, and
the colour and weight alone are enough to keep a label quieter than anything
said. One line, ellipsised — the label names what happened, the drawer says it.

**A thought streams where it is being written.** While a block is live its
last few lines run under the "Thinking…" label, faded at the top, and go when
it closes. Only the tail is laid out, since that is all that is shown and the
whole message rebuilds per delta.

The drawer opens at six tenths of the screen and grows with what is in it to the
whole of it; sized to its content alone, a one-line output was a strip at the
bottom of the window. On a wide window it is 960 wide rather than
Material's 640. It is a route, so the back key closes it and nothing had to be
written for that. It is drawn after the app's dialogs — their surface, a
headline title, a status line under it, actions beside the close button, and
output in code blocks (`codeBlockDecoration`) — while keeping a drawer's layout
of labelled sections, since it is swiped or tapped away where a dialog is not.
`ActivityCard` is that drawing, whoever feeds it: a thinking block's drawer and
every run's. A `bash` drawer sets the command apart as a `!` message is, keeps
what else the call was given as its Arguments, and says the exit code in the
status line.

**And it streams.** A label is the wrong thing to hold an open drawer's
content: it is rebuilt per delta, folded into a collapsed run when its block
closes, and gone when the list scrolls past it. So the chat page puts an
`ActivitySource` above each message — a `select` of the chat's own view state
down to that message, its running command's output and whether a turn runs —
and a label hands the drawer a `follow` that re-reads its part from it: a
thinking block by its index, a tool run by its call id. While what it follows
is live the drawer says so beside its title, ends in a caret, and keeps to
the end the way the conversation does (`ScrollFollow`); a running `bash`
shows what it has printed so far as its output. With no source above — a
bubble pumped alone — the drawer is what it was opened with.

**A `task` drawer draws the sub-agent's own transcript** under the prompt, as
a `MessageBubble` — the same labels a reply has, opening drawers of their own.
`subAgentTranscriptProvider` follows it off the repository, or off the hub for
a mirrored chat, the way `chatViewProvider` picks its controller; it lives as
long as the drawer is open. The bubble sits under its own `ActivitySource`
(`subAgentLiveProvider`), so a label inside follows the sub-agent rather than
the parent's reply. It is live while the transcript's log is open and its chat
runs a turn, since a log left open by a killed process is not a run going on.
Where there is no transcript the drawer shows what the call returned instead.

What a reply is set as, and the list that scrolls the conversation, are in
`packages/entoli_core/lib/view/chat/widgets/AGENTS.md` — read it for "How a
reply is set", "Formulas", "Code blocks" and "The scrolling list".

Selecting a reply and copying it is in
`packages/entoli_core/lib/view/chat/selection.md` — read it for the selection
area, the copy formats and the clipboard channel, and the message's action
row.

### A compact turn, and its divider

`/compact` is a callback, not a prompt: the composer dresses for it (an
`auto_awesome` icon, and the send button named for what the callback does —
lighter than the shell's dressing, since nothing runs on the machine and no
model is asked), and the send's dispatch and why a running turn refuses it are
in "Callbacks, and the wired skill" in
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
and when the chat's model changes to one with a smaller window, the divider its
only evidence, the way the memory extraction's note is. A turn the user starts
while one runs waits for it: started under it, the turn would send the session
sized against the old window, and to a CLI program that is one stdin line.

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
Retry arrives when the turn ends; a refusal — a `/compact` sent while a turn
runs — has nothing to retry and is cleared as that turn ends. It is view state,
not a log record: a turn opening clears it, and so does a marker landing.


## The plan, on screen

A `present_plan` call draws the plan it put to the user as a card
(`PlanCardView`, kind `entoli.plan`), labelled by `PresentPlanActivity`: every
task with whether it was done then, each opening to its details as markdown.
The call carries the card (`ToolCall.card`), snapshotted from `PLAN.md` when
the call started, so the plan is on screen above the Go panel and a later edit
to the file leaves what was presented as it was; the card's button opens
`PlanPage` for the plan as it stands now. The bar carries a checklist button
beside the running-turn spinner for as long as the chat has a plan, opening
the same `PlanPage` (`plan_page.dart`), the same list (`PlanTaskList`) with a
progress bar over it; on a compact bar that button is a labelled item in the
bar's menu instead. It opens in a drawer over the chat, as the chat's
settings do, and as a page when narrow.

The page and the bar button read `PLAN.md` off the chat's workspace through the
host's `plan`, not off a call: they show where the work stands now, ticks
included. In the app that is `planProvider`, which reads again when
`planRevision` moves — a result landing for a plan tool or a `write`/`edit` —
or when a plan record moves the plan's state, so a pause or clear shows the
file it left, rather than watching the file; a `bash` that rewrote it is picked
up at the next. A mirrored chat's plan is asked of its home device over the
sync channel (see "Attachments" in
`packages/entoli_app/lib/data/sync/mirroring.md`), so the page draws it at
either end, while the card's snapshot travels in the log with the call.
`PlanPage` shows the state where it is not active (paused, done, cleared)
beside the progress, read off the host's `view`.
