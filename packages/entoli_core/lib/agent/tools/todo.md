# The task list in detail

The detail behind "The task list (the `todo` tool)" in
`packages/entoli_core/lib/agent/tools/AGENTS.md` — the `todo` tool, the list on
the log, the stop nudge and the reminder. Read it when changing them.

## The task list (the `todo` tool)

`todo` is the plan's light half: a checklist for work of several steps that
nobody needs to approve. Claude Code's `TodoWrite` is the model — the same
`{content, status}` items and wire names, the shape models are trained on.
The plan is for work the user asked to agree to first (see "When to plan" in
the coding skill), and before this a turn too small for one showed nothing
of how far it was.

**Every call is the whole list, and the newest call is the list.** Nothing is
kept beside the conversation: `TodoList.latestIn` reads it back off the log,
so a rewind takes it away with its message, a mirror has it with the reply,
and there is no file for a command to rewrite behind the tool's back. A call
that was refused wrote nothing.

**The list belongs to the chat, not to the turn.** A reply that stops with
tasks left leaves them on screen for the next one, and the newest call anywhere
in the log is the list until a newer call replaces it or an empty one clears it.
Clearing is the model's to do, never a turn boundary's, and the tool's
description is what tells it to: without that a finished list never goes. In an Omada room the strip shows the newest list whoever wrote it.

**The result reads the list back** — what is in progress and what is left —
rather than "ok". That is half of what the tool is for: each call puts what
is left in the newest part of the context, where a long turn's original
request is far behind under command output. One task in progress at a time
is the one rule enforced, the call refused otherwise, since it is what keeps
a step from being passed over unmarked.

**A turn that stops with its own list unfinished is told so once**, through
`beforeStop`, after the plan's tasks-left note. Its own: `Turn.todos` is what
this turn's calls wrote, so a one-line question is not sent back to a job an
earlier reply left. Once, because the loop keeps a budget per tool
(`stopNudges`: the list's one) inside its own, so a stop after the reminder is
taken as meant. The reminder names the ways out — drop a task, clear the list,
or say which are left and why — and the description asks for the same. That
report is the model's own and nothing checks it; the reminder and the open
tasks still on screen are what keep it honest.

**The user's word takes precedence over the reminder**, at a stop and at a
turn's opening alike, and the reminder says so before it says carry on. It
arrives in the user's seat, and a model read a bare "carry on" as a go-ahead
over the user's own "one at a time", working through fourteen tasks it was
asked to take singly. "Precedence", not "before": the opening reminder is
logged ahead of the prompt, so a position would point the wrong way.

**Compaction carries an open list.** Where the newest list is behind the
marker, has nothing written after it and still has tasks open, the summary
message ends with it as `TodoList.carried` words it (`_carriedTodos` in the
projection, through the summary's generic `carried` text), since the
summarizer's prose would only paraphrase it. Only the viewer's own replies'
lists, as a peer's tool calls are never projected.

**A later turn is reminded of an open list, off the log.** `TodoReminder`
(`model/todo_reminder.dart`) is both what a stop is told and this. Where a
fresh turn finds the viewer's list unfinished and `TodoReminder.gap` messages
since it was written or last reminded of, the turn opens with the list as a
system-role `<system-notification>`, logged ahead of the prompt. Nothing is
counted beside the log, the last reminder on it being the mark. A prompt
already on the log (a queued say, a mention list's later member), a
regenerated branch and a command that runs no model get none.

Under an approved plan the description points at `plan_done` instead, so the
two never track the same work. Offered where the plan is: not to a
sub-agent.
