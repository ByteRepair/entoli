# Goals, plans and callbacks

See `AGENTS.md` for the section index.

## Callbacks, and the wired skill

A `/skill` flagged `metadata: invocation: callback` runs code instead of
expanding its body as a prompt template — the same one `/` namespace the
opencode-era offered commands under, where frontmatter decided what a send
meant, restored under the built-in backend with the key the spec's `metadata:`
map carries. What the callback does is the closed set in
`packages/entoli_core/lib/model/wired_skill.dart` (`WiredSkill`), and the
bundled `compact`, `goal` and `plan` skills are the ones that ship. The body of
a wired skill is the user's documentation, never sent to a model —
`promptReferences` does not record one and `expandedPrompt` refuses to expand
one, so the conversation never gains prose pretending the model read it.

**The check is the `shellBypassCommand` pattern**: one function read by every
place that must not route a callback message to a model. The dispatch is in
`ChatRoom.send` before the room's guards (refusing, not queueing, while
a turn runs — a callback mid-turn is the session the turn is rewriting), and
the same read covers the title namer, the resume offer (`endsUnfinished`), the
composer's dress-up, and the Omada author stamp. A name in the enum dispatches
whether or not the library still holds the skill — the reader of a turn being
resent cannot ask what the frontmatter said when it ran — which is also the
one cost: a user's own skill shadowing a wired name is not offered as prose.

`/goal` and `/plan` are the callbacks whose turn can be a model's: setting or
resuming a goal, and resuming a plan, change the work and then start it.
`wiredRunsModel` says which, and the readers that keep a callback from a model
ask it where it matters — such a turn is resumable (`endsUnfinished`), and the
title namer names the chat from the objective. It still addresses nobody and
never steers (`isCommand`), so it goes to Athena.

## Tracked work

A chat has one tracked work, and one kind of it at a time: a goal — what done
means — or a plan — the steps. The newest takes the chat over: setting a goal
clears a plan that stands, and a plan's Go clears a goal, each with its own row
saying it was replaced (`workReplacedByGoal`, `workReplacedByPlan`). What
stands is anything not cleared, a done plan or a met goal included, so the
strip shows one work and a stop reads one. A `PLAN.md` with no record is not
tracked work: it keeps its old tasks-left note, and a goal that stands takes
the stop over from it.

**One lifecycle, two kinds.** `model/room/tracked_work.dart` (`TrackedWork`) is
the base both `GoalChanges` and `PlanChanges` extend, and it runs the verbs:
`sent` asks the command what it does to the work as it stands (`onWork`) and
the room carries that out, and `opened` writes the mark of a command that opens
a turn after the prompt. The base also holds the room as the one writer
(`write` — the record after the message, the mark added to the chat at once),
the `answered` row for a command that changes nothing (`answer` over the kind's
`writeAnswered`), and `start` for a command that runs a turn only while the
room is idle. A mark that starts work (`WorkChange.startsWork`: a goal's set, a
plan's Go) carries the other kind's clear (`clearRecord`) in the same append,
through the `clearsOther` the room wires in `TrackedWorks`
(`model/room/tracked_works.dart`) — the pair the room holds both kinds in and
talks to for both — so the hand-over is one line of the log and never half of
one. `model/work.dart` holds the terms: `WorkChange` (`changesWork` skips an
answered mark, `startsWork` takes the chat over), `WorkState` (`isActive`), and
the command vocabulary — `WorkCommand` (`onWork`) over the sealed `WorkStep` a
command answers with (`WorkAnswers`, `WorkMoves`, `WorkStarts`), each carrying
the mark's `WorkEntry` (the detail and the reason it stands where it does).
Each kind keeps what is its own: its mark, state and record types, its fold
(`stateOf`), its verbs (`GoalCommand`/`PlanCommand`), and what its stops mean.

**The stop order.** The loop decides a stop in one place: a goal that stands
takes it — the stop is put to the reviewer (`_reviewGoal`), and the plan's
tasks-left note is not asked; otherwise the plan's note (where the turn was
handed the plan's tools, bounded by `maxStopNudges`) and then the other tools'
`beforeStop`. A chat holds one tracked work at a time, so a plan with a record
is never beside a goal; a `PLAN.md` with no record gives way to one the same
way. A turn with no goal never calls the reviewer.

**Records are the state; `PLAN.md` is the content.** The goal's objective lives
only in its records; a plan's tasks are `PLAN.md` (see "Plans"), and the log
keeps only its lifecycle.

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
`GoalEvent`, and the room appends it after the reply through the one append
queue, as it does a job's end. Each is applied to the room's chat at once, which
is what the running turn reads — `TurnSettings.goal` is a reader over the room's
copy, handed through `Agent` — so a pause mid-turn lands before the next review.

**Each mark is a row.** `Transcript.of` puts a `GoalRow` after the message the
mark names, drawn as an activity label — "Goal set: …", "Goal met: …" — that
opens a drawer with where the goal stood after it, why, and the goal prompt
the model was given (`goalKickoff`). See "The work, on screen" in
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
`PlanEvent(activated, title:)` and the room writes it after the reply — Go
being what starts a plan, it clears a goal that stands (see "Tracked work"); the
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
