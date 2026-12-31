# The plan in detail

The detail behind "The plan (PLAN.md)" in
`packages/entoli_core/lib/agent/tools/AGENTS.md` — the `PLAN.md` file, its
tools, `present_plan` and the lifecycle. Read it when changing them.

## The plan (PLAN.md)

The plan is a `PLAN.md` in the chat's own workspace — the directory the model
works in, so the model can read it and edit it around the tools, and the
project workspace stays work another conversation picks up. The file is also
the model's own writing: the tools are line edits over it, never a
re-serialization, and its parser (`PlanDocument` in
`packages/entoli_core/lib/model/plan.dart`) is deliberately liberal — a bare
bullet is a pending task — so a plan the model wrote by hand still reads.

**A task is a title and a plan.** The title is a bullet at the start of a
line; its details are the lines indented under it, a markdown list item's
continuation. That is why a task must start at column 0: a list inside a
task's details is part of the details, not tasks of their own. One-line tasks
were what the user was asked to approve before, and a list of titles said too
little to approve or to work from.

Four tools. `plan_add` records a task (creating the file when there is none),
one call per task, and refuses a call without `details`; `plan_done` ticks
one, by number or by enough of its text to identify it (ambiguous is refused
with the candidates, not guessed), and **takes the next** — marks it in
progress and answers its details — so working through a plan is one call per
task. Go on `present_plan` takes the first the same way, so the work starts
from what the user approved with no call spent asking for it, and yields a
`PlanEvent(activated)` so the room records the plan's start in the reply, after
the call it came from.
The last `plan_done` yields `PlanEvent(done)`. `plan_next` remains for picking
a plan back up. The trio rides the floor beside the file tools — no shell
needed, so a turn without one has them — and is dropped for a sub-agent through
the `oneShot` flag.

**The plan's lifecycle is the log's** — active, paused, done, cleared — and
`PlanStop.read` is how a stop reads it for the tasks-left note: only an active
plan (or one with no record and a task in progress) carries on. A turn not
handed the plan's tools gets no note, and an active goal takes the stop over
from the plan's: the note is asked only while none is, a chat holding
one tracked work at a time. The user's verbs land mid-turn like `/goal`'s. See
"Plans" in `packages/entoli_core/lib/model/goals.md`.

`present_plan` is the end of planning, and it is the ask tool with a fixed
question: it raises `QuestionRequestEvent` with Go, or changes typed into the
panel's own answer field (see "Questions" in
`packages/entoli_core/lib/agent/tools/questions.md`), on the `answer`
completer. It publishes nothing. The call carries the plan as a
`PlanCard` snapshot of `PLAN.md` taken before the question is raised (see "The
plan, on screen" in `packages/entoli_core/lib/view/chat/AGENTS.md`), so the
plan is on screen above the panel without a page to open. It used to render the
plan into an artifact, which made a card of every plan whether a page helped or
not; a diagram is now the model's call, made with `artifact`. The panel takes
the composer's place exactly as for
`ask_user`, and a sync mirror renders it the same way — the questions travel
as the request's document (`planApprovalQuestionsJson`), since the call's own
arguments name a title, not a question. The verdict is the tool's result, so
the projection words it with zero changes. The tool is offered where `ask`
is: a headless turn and a sub-agent fold `ask` out of their takes (a Go/Deny
nobody answers would park it on a completer). Nothing answered reads as
"finish the turn", never as "start".

The workflow is the coding skill's ("When to plan", "Plan first"), not the
system prompt's — the prompt carries only the one tool-fragment line, the
skill carries when a plan is wanted at all, what a task's details hold, and
the do-not-execute-before-Go rule. **A plan is for work the user asked to be
done**: a question, research, or a conversation about what the change should
be is answered in prose. The skill used to say "any coding task", and a
"so what's the plan?" asked while still deciding became plan tools and an
approval panel in front of a user who wanted an answer. An unanswered panel
reads "end the turn, the plan is waiting for Go", never "start".
