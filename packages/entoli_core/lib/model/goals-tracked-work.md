# Tracked work

See `goals.md` for the section index.

## Tracked work

A chat has one tracked work, and one kind of it at a time: a goal — what done
means — or a plan — the steps. The newest takes the chat over: setting a goal
clears a plan that stands, and a plan's Go clears a goal, each with its own row
saying it was replaced (`workReplacedByGoal`, `workReplacedByPlan`). What
stands is anything not cleared, a done plan or a met goal included, so the
strip shows one work and a stop reads one. A `PLAN.md` with no record is not
tracked work: it keeps its old tasks-left note, and an active goal takes
the stop over from it.

**One lifecycle, two kinds.** `model/room/tracked_work.dart` (`TrackedWork`) is
the base both `GoalChanges` and `PlanChanges` extend, and it runs the verbs:
`sent` asks the command what it does to the work as it stands (`onWork`) and
the room carries that out, and `opened` writes the mark of a command that opens
a turn after the prompt. The base also holds the room as the one writer
(`write` — the record after the message, or at `afterParts` in it where the
turn reports one, the mark added to the chat at once),
the `answered` row for a command that changes nothing (`answer` over the kind's
`writeAnswered`). A command that runs a turn is said through the room's `say`,
queued behind a running turn as any say is, and its mark written by `opened`
when that turn comes. Behind a queued `/goal` or `/plan` (`_workWaits`) every
command queues, even one that changes nothing, and `opened` asks it again
against the work as it stands then: a `/goal clear` sent after a queued
`/goal B` clears B rather than landing first and leaving B set. A mark that starts work (`WorkChange.startsWork`: a
goal's set, a plan's Go) carries the other kind's clear (`clearRecord`) at the same place and in the
same append,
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

**The stop order.** The loop decides a stop in one place: an active goal
takes it — the stop is put to the reviewer (`_reviewGoal`), and the plan's
tasks-left note is not asked; otherwise the plan's note (where the turn was
handed the plan's tools, bounded by `maxStopNudges`) and then the other tools'
`beforeStop`. A chat holds one tracked work at a time, so a plan with a record
is never beside a goal; a `PLAN.md` with no record gives way to one the same
way. A turn with no goal never calls the reviewer.

**Records are the state; `PLAN.md` is the content.** The goal's objective lives
only in its records; a plan's tasks are `PLAN.md` (see "Plans" in `goals.md`),
and the log keeps only its lifecycle.
