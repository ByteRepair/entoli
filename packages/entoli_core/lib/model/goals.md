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

A chat has one tracked work: the goal layer, the plan layer, or both, paired as
the same work — the goal is what done means, the plan is the steps. At most one
of each. A work of either layer alone behaves as each always did; both is a
plan whose acceptance a reviewer checks once its tasks are done.

**One lifecycle, two kinds.** `model/room/tracked_work.dart` (`TrackedWork`) is
the base both `GoalChanges` and `PlanChanges` extend. It holds what the two
share: a record after a message, the fold from marks to state, the room as the
one writer (`write`), the `answered` row for a verb that changes nothing
(`answer`), and `start` for a command that runs a turn only while the room is
idle. `model/work.dart` holds the terms — `WorkChange` (`changesWork` skips an
answered mark), `WorkState` (`isActive`), `WorkMark` (what a record leaves on
the chat). Each kind keeps what is its own: its mark and state types, its fold,
its command parser, and what its stops mean.

**The stop order.** The loop asks, in order: the tools' `beforeStop` (the
plan's tasks-left nudge, bounded by `maxStopNudges`), and past those the goal's
reviewer (`_reviewGoal`). `BuiltinAgent._planHasTheFloor` is the gate between
them: while the plan is paused, or active with any task open, the goal reviewer
is not asked — pausing the plan therefore pauses the work. A done or cleared
plan leaves the goal to the reviewer, which is how a paired plan gets its
acceptance checked once the steps are ticked. A turn with no goal layer never
calls the reviewer.

**Records are the state; `PLAN.md` is the content.** The goal's objective is a
string and lives only in its records. A plan's tasks are `PLAN.md`, a file the
model edits with the plan tools and the user can edit in the workspace
explorer; the log keeps only the plan's lifecycle. A `plan` record is a new
record type, so `SyncIdentity.protocolVersion` moved to 16 with it.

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
written — `goalOf` skips them, the drawer says "No change" rather than naming
a state the row never left the goal in, and no kickoff is shown for one, since
none was sent. A chat with nothing said in it yet has no message for a record
to stand after, so the answer is said as its own message first, which is what
gives a `/goal clear` on a fresh chat somewhere to land. Replay keeps the ones
whose message is live, in thread order, as `Chat.goals` (`GoalMark`s), and
the goal as it stands is their fold (`goalOf`, read as `chat.goal`): a set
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
the same thing, and one the user cannot set. A turn that hits it ends as any
does at its limit, offered to Continue, with the goal still active. What the
step limit cannot catch is a model that stops without doing anything, which
spends a step each time to no end: `maxGoalStalls` (3) reviews in a row after
stretches with no tool call, in one turn, pause the goal.

## Plans

**The plan's lifecycle is the log's, and its tasks are the file's.** The
`plan` record carries `activated`, `resumed`, `paused`, `done`, `cleared` or
`answered`, with an optional title naming the plan a mark is about; replay
keeps the marks whose message is live as `Chat.planMarks`, folded by
`planStateOf` (read as `chat.planState`) into `PlanState`. `cleared` is kept as
a tombstone rather than folded to null, so a cleared plan is not mistaken for
one never started: a plan's file is left as it was, and its stale in-progress
task must not go on nudging. `PLAN.md` is never touched by a record.

**Activation and ending are the turn's.** `present_plan` on Go yields a
`PlanEvent(activated, title:)` and the room writes it after the reply; the last
`plan_done` yields `PlanEvent(done)`. As with goals, an event goes out from the
turn and the room is the one writer, through `PlanChanges.moved` and its one
append queue, applied to the room's chat at once. A `done` with no live plan
writes nothing.

**`/plan` is the user's verb.** `/plan pause`, `/plan resume` and `/plan clear`
(`cancel`, `stop`, `off`, `reset`, `none` too) come from `planCommandOf`;
pause and clear write their record mid-turn with no message and no turn, and
resume starts one like `/goal resume`. A verb that changes nothing leaves a
`PlanChange.answered` row saying what it found. A cleared plan answers as none:
its file is still there to read, but it is not resumed.

**The stop nudge reads the state first.** `PlanDoneTool.beforeStop` returns
nothing for a plan that is paused, done or cleared; while a plan is active it
carries on while any task is open (pending or in progress), and a plan with no
record — one written before records existed, or without Go — keeps the
in-progress rule it always had. `TurnSettings.plan` is a reader over the room's
copy, handed through `Agent` like `goal`, so a pause or clear mid-turn lands
before the next nudge. With a goal layer paired, the reviewer waits until the
plan has nothing open (`_planHasTheFloor`). The approval classifier's `task`
context is the in-progress task only while the plan is active.

Both layers draw above the composer as one `WorkStrip`, the plan layer steering
the controls while it is active or paused, and each record leaves a row in the
conversation — `GoalRow`, `PlanRow` — drawn as the activity label the kind's
`planChangeLabel` names.
