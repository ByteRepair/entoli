# Goals, plans and callbacks

See `AGENTS.md` for the section index. Callbacks and tracked work have their
own notes beside this one.

## Callbacks, and the wired skill

See `goals-callbacks.md` — "Callbacks, and the wired skill". Read it when
changing what a callback runs, and the readers that keep one from a model: the
`WiredSkill` set, the `shellBypassCommand` pattern, and the `/goal` and
`/plan` callbacks whose turn a model answers.

## Tracked work

See `goals-tracked-work.md` — "Tracked work". Read it when changing a chat's
tracked work: one kind at a time with the newest taking the chat over, the
lifecycle `TrackedWork` runs for both kinds, `model/work.dart`'s terms, the
stop order, and records being the state while `PLAN.md` is the content.

## Goals

`/goal <objective>` is Claude Code's `/goal` and OpenCode's, with the same
split of who decides: the working model never marks its own goal done. Each
time a reply ends with no tool call, a reviewer reads the conversation and
answers met, carry on, or blocked; the agent's claim is not evidence. See
"The agent loop" in `packages/entoli_core/lib/agent/loop.md` for the review
itself.

**The goal is the log's.** Every change to it is a `goal` record —
`set`, `resumed`, `paused`, `cleared`, `met`, `blocked` — naming the message
it comes after, as a `compaction` names its boundary. `answered` is the one
that changes nothing: a command with nothing to clear or pause and no goal to
resume, and `/goal` alone, still say what they found, as a row reading
`Goal answered: …`. `GoalChange.changesWork` is the one place that fact is
written — `ChatGoal.of` skips them, the drawer says "No change" rather than naming
a state the row never left the goal in, and no kickoff is shown for one, since
none was sent. A chat with nothing said in it yet has no message for a record
to stand after, so the answer is said as its own message first, which is what
gives a `/goal clear` on a fresh chat somewhere to land. Replay keeps the ones
whose message is live, in thread order, as `Chat.goals` (`GoalMark`s), and
the goal as it stands is their fold (`ChatGoal.of`, read as `chat.goal`): a set
starts one, a clear ends it, the rest move the one there is, and a mark about
another objective — a verdict landing after a new `/goal` — moves nothing.
So a restart reloads the goal by reading the log, and a rewind past the
`/goal` that set it takes it away with the message, as a rewind takes a
compaction. Nothing keeps the goal beside the log; it used to live in
`meta.json`, and was moved here so that what the conversation shows and what
the goal is cannot disagree. A new record type is what a build from before
this stops decoding at, as `compaction` was when it landed.

**The room is the one writer.** `/goal <objective>` and `/goal resume` write
theirs as the turn opens (`GoalChanges.opened`), after the prompt; `pause` and `clear`
write theirs after the last message, mid-turn or not, and nothing else — no
message, no turn. The review is the agent's but the record is not: a verdict
that moves the goal (met, blocked, or the stall pause) goes out as a
`GoalEvent`, and the room appends it to the reply being written through the
one append queue, as it does a job's end, saying how many of the reply's parts
came before it (`afterParts`). Each is applied to the room's chat at once, which
is what the running turn reads — `TurnSettings.goal` is a reader over the room's
copy, handed through `Agent` — so a pause mid-turn lands before the next review.

**Each mark is an activity label.** `Transcript.of` draws the mark — "Goal
set: …", "Goal met: …", "Plan started: …" — opening a drawer with where the
work stood after it, why, and for a goal the prompt the model was given
(`goalKickoff`). A mark that landed in a reply still being written carries
`afterParts` — how many of the reply's parts came before it — and is drawn in
that reply after them (`MessageRow.inserts`), so a plan's start stays under the
call Go accepted as the turn goes on. Every other mark is a `GoalRow` or
`PlanRow` after the message its record names. See "The work, on screen" in
`packages/entoli_app/lib/ui/chat/widgets/AGENTS.md`.

What reaches the model is the two commands that start work. `/goal
<objective>` and `/goal resume` are user messages as typed, and the
projection words them — `goalKickoff`, `goalResumedText` — so the model is
told the goal, that a reviewer will check the evidence, and to stop and say so
when blocked. The records are never projected. `/goal` alone (and Claude
Code's `stop`, `off`, `reset`, `none`, `cancel` for clear) says where the goal
stands, as an `answered` row — never as `status`, which is drawn only beside a
running turn's spinner and so is read by nobody at rest. A one-word verb is the
verb; anything longer is an objective.

`GoalStatus` is active, paused, met or blocked; only active is reviewed, the
rest are kept for the work strip above the composer to show until cleared —
`WorkStrip`, each button sent as the `/goal` or `/plan` command it is. The `+`
menu's New Goal is `goalStarted`: `/goal ` at the head of the field, so what
was typed becomes the objective.

**No cap on rounds of its own.** A send-back is a step of the turn it happens
in, so the turn's step limit — the one the settings already give the user —
is what bounds a run of them; OpenCode's fixed 50 would be a second limit on
the same thing, and one the user cannot set. Off, the goal has no round cap
and runs until it settles or the user stops the turn. A turn that hits the
limit ends as any does at its limit, offered to Continue, with the goal still
active. What the step limit cannot catch is a model that stops without doing
anything, which
spends a step each time to no end: `maxGoalStalls` (3) reviews in a row after
stretches with no tool call, in one turn, pause the goal.

## Plans

**The plan's lifecycle is the log's, and its tasks are the file's.** The
`plan` record carries `activated`, `resumed`, `paused`, `done`, `cleared` or
`answered`, with an optional title naming the plan a mark is about; replay
keeps the marks whose message is live as `Chat.planMarks`, folded by
`PlanState.of` (read as `chat.planState`) into `PlanState`. `cleared` is kept as
a tombstone rather than folded to null, so a cleared plan is not mistaken for
one never started: the file is left as it was, and its stale in-progress task
must not go on nudging.

**Activation and ending are the turn's.** `present_plan` on Go yields a
`PlanEvent(activated, title:)` and the room writes it into the reply, after the
call it came from — Go being what starts a plan, it clears a goal that stands
(see "Tracked work"); the
last `plan_done` yields `PlanEvent(done)`. As with goals, the room is the one
writer, through `PlanChanges.moved`. A `done` with no live plan writes nothing.

**`/plan` is the user's verb.** `/plan pause`, `/plan resume` and `/plan clear`
(`workClearWords`, as for `/goal`) come from `PlanCommand.parse`; pause and clear
write their record mid-turn with no message and no turn, and resume starts one
like `/goal resume`, from a paused plan alone. A verb that changes nothing —
resuming an active or finished plan among them — leaves a
`PlanChange.answered` row saying what it found. A cleared plan answers as
none: its file is still there to read, but it is not resumed.

**The stop nudge reads the state first** — the rule is `PlanStop.read` in
`packages/entoli_core/lib/agent/tools/plan_tools.dart`, and the loop's one
place for the stop order is "The agent loop" in
`packages/entoli_core/lib/agent/loop.md`. `TurnSettings.plan` is a reader over
the room's copy, handed through `Agent` like `goal`, so a pause or clear
mid-turn lands before the next nudge. The approval classifier's `task` context
is the in-progress task while the plan is active, or has no record.

One `WorkStrip` draws the work the chat holds, whichever kind it is, and each
record draws a `GoalRow` or a `PlanRow`; see "The work, on screen" in
`packages/entoli_app/lib/ui/chat/widgets/AGENTS.md`.
