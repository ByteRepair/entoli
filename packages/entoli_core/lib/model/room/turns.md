# When a turn is over

See `AGENTS.md` for the section index.

## When a turn is over

`Turn.finish` drains the append queue and writes the `turnEnd` record before the
turn leaves the table, which is what `isRunning` reads. Returning earlier would
report a finished turn whose last records are still in flight, and closing the
app in that window would lose them — and would leave a log that reads as killed
when it was not. The window is milliseconds on a disk. A write that fails still
has to clear the flag, or the composer stays disabled with nothing running.

**A stop ends the sitting, whenever it lands.** A `Sitting` is the room's
speaking from one stop to the next, which may be many rounds: each turn keeps
the one it was seated in, a say being written the one it was made in, and
`Floor` holds the current one. `_stopAll` stops it at once (`Floor.stop`),
whether or not a turn is seated, and the room starts another.
The schedule is cleared, so a pass still seating members seats no more, and
what is said from there is the next sitting's. Whatever was begun in a sitting
asks it before going further: a turn whose end was already decided (its close
or its unread says being written, or it had left the table) hands off to no
one. A turn is stopped only through its sitting, a stop held for its say
included (`_stopIfHeld`), so it takes no more steers; what is said meanwhile
waits, and is dispatched as the stopped turns finish. The first stop is the
one that stands.

**A failure drops what waited, and the room goes on.** A turn that fails
clears the schedule as it ends, before anything is awaited
(`Floor.turnFailed`): the says queued behind it are not said, no reply parked
beside it hands off, and its own unread says stay on the log unsent. Nothing
else of the room ends with it. A sibling still speaking is steered as before,
and its reply, finishing later, settles and hands off like any other; what is
said from the failure on is answered.

**Whoever asked hears, whichever way it went.** `Floor` and `Steers` tell
`Answers` every say left with nothing to answer it — dropped from the
schedule, being written as the room stopped, unread by a turn that failed or
was stopped, or taken back — and whoever asked with one is answered with
nothing. Whoever asked with a say a turn answered or read hears at that turn's
own end, with that turn's reply.

**What was left running can start the next turn.** How a report is made and
heard is in "Hearing what was left running" in
`packages/entoli_core/lib/agent/subagents.md`; the room's half is `Background`,
which prompts the room with it (over `system_notification.dart`'s one format),
and `Background.wakeIfQuiet`, which wakes the agent for the first report no
call carried — not while the floor is held, whose end wakes it. A stop waives
what is unheard once its turns are over (`Background.stopWhile`), a report
landing as they wound down included, and nothing wakes meanwhile; a hold the
room was stopped under waives at its end too. No wake talks over a stop, so the
reports wait for the next turn's notes and no longer keep the room open; a turn
seated clears the waiver, and one seated during the stop keeps it from being
set. It goes through `_prompt` like anything said, so it is on the
log as a user message and a reload words it the same; the bubble draws a user
message that is a system notification as "System" rather than "You", and a
steer that is one — the plan's tasks-left note — as "System, while it worked".
A job's report also carries what the room writes for it, the `jobEnded` call
event, so nothing is looked up in a list about to drop it. A wake's prompt
carries `MessageSender.app`, so the room never mistakes it for the say whose
turn it carries on.

**A turn's opener can carry a note from the app.** A fresh turn's opening
writes the task list's reminder ahead of the prompt as a system-role notice
addressed to the member whose turn it is — one write with the prompt and
reply (`Opening`), never a turn of its own and never through the user's
steering inbox, which is the user's to withdraw and queue. The projection
words a notice as what the app said (`noticeTurnText`), never as the user's
mail, and `MessageRole.system` keeps it out of the prompts, chapters and
actions it is not one of.
