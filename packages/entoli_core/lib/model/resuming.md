# Carrying on an interrupted turn

See `AGENTS.md` for the section index.

## Carrying on an interrupted turn

The design is deliberately dumb. Nothing resumes on its own, nothing is told to
the model about what the interruption may have done, and nothing is written to
tidy up a turn the user walked away from. Three routes out of an interrupted
turn, all the user's: press Continue, press Regenerate, or say something else
and carry on with the incomplete reply still in the conversation.

`endsUnfinished` is the whole of the classifier: the last message of the thread
being read, if it is a reply, and the last record naming it. `TurnEnd.resumable`
decides — missing means the process was killed, `error` means the turn gave up
and `stepLimit` means it hit the step limit, and nobody chose any of them;
`done` finished and `aborted` is the one case where
the user has already said to stop. It is on the enum because two places ask, the
log's reader and the turn closing itself, and they have to agree or the
offer flickers on the next reload. `chatFrom` is the classifier and `replayTree`
together, and it is what both stores load through.

Only the **last** reply is asked about, and that is the rule rather than a
shortcut. Every turn is marked, so a reply in the middle of a conversation can be
left open — kill a turn, then type something new instead of carrying on, and that
one stays open for good. It is still not resumable: resuming appends to a
message, so continuing one from the middle would put new work before turns that
already happened and that the model has since built on. Nothing reads it either,
so nothing closes it; a tidy-up record would be written for no reader.

A turn the user opened with `!` is never offered either, whatever closed it or
failed to — the same rule once more. Resuming appends to the reply, and a
command has nothing to append: the only way to carry one on would be to run it a
second time, which is not continuing it. See "Running a command yourself".

**"Last" is now the last of the thread being read**, which means the offer moves
as the user cycles. Kill a turn, regenerate, and step back: the reply that was
killed is the end of *its* thread, so it is offered again and carrying it on
still only ever appends. That is the same rule and not an exception to it — the
reason the middle of a conversation is refused is that there are turns below it,
and on that thread there are none. It does mean `Chat.unfinished` is answered per
thread rather than per chat, so the `ResumeBar` can appear and go as the arrows
are pressed.

A turn killed before the model said anything is the one case with nothing to
step back to: it is offered to be carried on *and* it is what
`Chat.worthAThread` refuses, so pressing Regenerate takes away the reply
Continue would have appended to. Both are right — there is nothing in it either
way — and they are on screen together only because the offer is about the turn
while the counter is about what the turn produced.

One assumption is worth naming because it is invisible: an open log means nothing
is running only because a turn cannot outlive the process running it. The
foreground service does not break it — the turn stays in the app's own isolate
and the service only keeps that process alive, so the UI that comes back is the
one that never stopped listening. A second engine would break it, and that is
the reason there is not one. See "Staying alive off screen".

**A kill is no longer the only way to leave a log open.**
`ChatController.interrupt` does it deliberately: it cancels the agent and lets
the turn close with no terminal record, so the chat offers Continue exactly as
one killed with the process does.

It is deliberately not `TurnEnd.aborted`. That reason means the user pressed
stop, and it is the one outcome `resumable` refuses — the app does not offer to
carry on something somebody chose to end. Nobody chooses an interruption, so it
reads as what it is: a turn that stopped being written down.

The mechanism is one mark rather than a second teardown. `Floor.stop` takes
a `Stop` — `abort` or `interrupt` — and marks the turns' `Sitting` before
the agent is cancelled: cancelling closes the stream, so `Turn.finish` can run from the
stream's end instead of from the caller, and both have to decide the same
thing. The finish then reads a `TurnEnd?`, and null is the no-record case —
the same `?? true` that `endsUnfinished` makes of a log missing one, so the
state on screen and the state a reload would build cannot disagree.

**Anything that stops watching a turn it did not choose to end wants this.** A
voice session handing the microphone to another is one — see "Taking turns".
`AppSession.dispose` is the other, through `interruptLiveTurns`: a restore or a
relaunch used to abort every live turn, so work nobody stopped came back
recorded as though they had.

It reaches only the chats a `ChatController` is already driving, and a
trigger's turn now has one — `TriggerRunner` drives the turn through
`ChatController` via `TurnSender`, the same path the user and
`VoiceController` take, so `interruptLiveTurns` reaches it.

`Chat.unfinished` carries the answer out of the store as a bool — an id would
only ever be `messages.last.id`, an invariant nothing could enforce. The chat page
draws a `ResumeBar` above the composer from it, with the turn's age on it:
continuing one from ten minutes ago is a different proposition from continuing
one from a week ago, and only the reader can tell which this is. The room
sets the flag to what a reload would now say, so a turn that gives up is offered
straight away rather than only after the chat is opened again.

Continuing **adds to the same reply** rather than starting another. There is one
assistant message per turn and the interrupted turn is not over, so
`Turn.carryOn` seeds the recorder's `_logged` with the parts the log already
holds and a checkpoint writes only what this turn puts on the end. The message
is then closed by a second `turnEnd`, which is why the classifier reads the last
record naming a message rather than the first — and why `TurnRecorder.outcome`
is turn-scoped rather than read off the reply's parts, which is what it used to
be. One message was one turn until this landed.

`BuiltinAgent.resume` is `run` without the task, over a session rebuilt from
`projectionOf` the conversation **whether or not one is already held**. Not
because a held session would double anything — it holds those messages exactly
once — but so that carrying on in the same process and carrying on after a
restart put the same thing in front of the model. A checkpoint that failed is
swallowed on purpose, so a live session can hold more than the log does, and it
is the log the user is reading. What it adds — `continueTask`, the reason the
turn is being asked again — it takes away when the turn is over; see "The
projection" in `projection.md`.

`AgentBackend.resumeTurn` is a method of its own rather than a flag on
`sendPrompt`, because there is no prompt: no text, no attachments, no `/skill`
or `@agent` to expand. Its `@agent` prompt comes off the last user message of the
history — off that message's own record of what the name meant, so a turn
interrupted last week carries on under the agent it started under. What the two
share is `TurnSettings`, resolved once by `ChatRepository`.

The projection's answer to a call whose result never landed is the other half of
this, and it is **one wording for every tool**. Which tool it was is in the call
the model can already see, and refining "it may not have run" per tool is
second-guessing an interruption nothing witnessed — that was tried and removed.
It splits only where `_toolResultText` already splits, since an `ask_user` is answered
in prose either way. Answered rather than dropped, tempting as dropping a
re-runnable read is: the call is in `conv.jsonl` and on the screen, so a model
with no memory of making it is a model that disagrees with the conversation the
user is reading, and the thinking and any command that did land in the same
response would go with it.
