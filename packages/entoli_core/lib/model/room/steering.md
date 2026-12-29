# Steering a turn

See `AGENTS.md` for the section index.

## Steering a turn

**Send over a running turn steers it.** `Steers.offer` hands the say to the
running turn it addresses — Athena's for a say naming nobody, a member's
for a say naming that one member — through the turn's `SteerInbox`, and the
composer shows it in the tray above the field until the turn reads it
(`ChatViewState.steering`). It is not on the log yet. The agent takes the
inbox at each step boundary after a step that ran tools, never before the
first (the prompt has just gone), and reports each say as a `SteerEvent`;
the recorder writes it into the reply as a `SteerPart`, and the projection
words it as a user message after the results it arrived behind
(`steerTurnText`). So the parity holds: the live session and a reload build
the same messages from the same parts. Anthropic folds it into the
tool-results message, which is what Claude Code does too.

**Inside the reply, not a message of its own.** A message between the
turn's halves would split one reply in two in the log, and the turn, its
`turnEnd`, Continue and Regenerate all treat a reply as one message. The
cost is that regenerating the reply drops what was steered into it, and
another participant's view of the reply (`_saidText`) does not include it.

**What the turn never reads is queued after it.** A reply with no tool calls
ends the turn without another step, and so does the step limit; at the turn's
true end the room closes the inbox and lands what is left as queued says, ahead
of anything sent while it closes. They dispatch at the settle like any queued
say, or stay on the log unsent where the turn failed or the room was
stopped. A `!` command, a say naming several members, or one whose addressee
is not speaking is queued from the start.

**The tray is one group, framed as the task strip is.** Its header counts
each kind and opens or closes the whole of it; open, the steers and then the
queued says follow, each kind under its label.

**A steered say can be read at the step the turn is on now.** `steerNow` asks
the turn whose inbox holds the say to read the box (`SteerInbox.preempt()`):
what it is blocked on ends — the running command or sub-agent is moved to the
background, the model stream it is streaming is cut, the calls left in the
message are answered `notExecuted` — and the box is taken at the step that
follows. Not offered while the room is `waitingOnYou`, and on a turn whose
shell cannot leave a job running a command is waited on as before.

**A steer's row offers four things.** Read now (`steerNow`), sent after the
turn instead (`queueSteer`), taken back into the composer (`withdrawSay`, its
files read back from the chat's `resources/` where sending saved them and
deleted there, ahead of anything typed since; a resend saves its own) or
removed (`removeSay`, its files deleted). A steered say is not on the log, so
none of that is written. A queued say's row offers three — sent at the next
step (`steerQueued`, a copy under an id of its own since the queued one stays
on the log), taken back, removed — and being on the log it is written down as
taken back before its turn (`RetractRecord`, `Retraction.beforeItsTurn`): the
projection skips it and the page draws no row for it. Unsent says left by a
stop or a failure are no longer waiting, and are drawn in the conversation,
which the next turn reads.

**What a call offers is in the view, not the host.** `ChatViewState.actions`
maps a call id to its `CallControls` — a command the chat waits on or a
sub-agent answering it — filled by `Background.list()` from the running jobs
and sub-agents. A card reads the one map for Stop and Run in the background,
on this device and on a mirror alike; there is no host method to stop one.

A mirror sends the queue flag with the prompt (`SyncPromptSend.queue`), is
sent the steered says with the turn's state (`SyncTurnState.steering`) and the
commands the turn waits on (`SyncTurnState.calls` — blocking jobs, which no log
carries), and so builds `CallControls` for them over `callStop` and
`callBackground`; a steered say is read with `steerNow`. A queued say is drawn
in the conversation as it lands.

**Abort stops the room whole.** Every running turn is ended `aborted`, the
queue of unsaid says is dropped, and the schedule is cleared — whatever
the user says next is the first thing of a new sitting. An interruption
(`interrupt`, the app going away) does the same to every turn but leaves
the logs open, so each reply offers to be carried on.

**Attribution rides the turn that asked for it.** Approvals, questions and
running sub-agents are keyed by the reply that raised them, so two turns
running beside each other hold their own banners; a finished turn's entries
leave with it, a sibling's kept. The status line and the retry row stay
page-level — they answer "is the turn alive", and there is one room on
screen.

**The lock is the room's rule, decided once.** What the lock once refused it
now queues ("A say is not refused: it steers, or it is queued" in
`contract.md`), but the rule's shape is unchanged: `send` and every driving
verb it guards check `isRunning` and decide there — queue, dispatch,
or refuse. Who may speak now is decided in the room and nowhere else.
The renderings are consumers: the composer's button, the app-bar spinner,
the message row's editability, all reading view state.

**The room's phase is one answer, not a combination.** `ChatViewState.roomPhase`
says who may speak: `open` (composer is the user's), `agentSpeaking` (a turn
has the floor; an empty composer shows Stop), or `waitingOnYou` (a turn is
waiting on answers — the composer's place is taken by the question panel).
The third outranks the second: a turn waiting on answers is still running —
the spinner stays up, editing stays refused — but what it wants is the user.
`roomPhase` answers "who speaks", never "is a turn alive": surfaces about
the turn itself (the spinner, editability, the `ResumeBar`'s `unfinished`)
keep reading `isRunning`. Approvals are not a phase — they overlay an open
composer, and stay their own list.

**A spoken exchange is the one reply no turn makes.** `ChatRoom.exchange`
takes what the user said aloud and what a live conversation's voice answered by
itself, and `VoiceExchanges` decides when it is kept: a `spoken` user message
and a reply by whoever would have answered, closed with a `turnEnd`
(`Floor.landAnswered`). One that opens the chat names it, as a first prompt
does. It is held while a turn runs, so it parts no reply from
its turn, and after one Continue could carry on, which is offered only on the
chat's last message. A spoken say made during a turn takes what is held along
as its `voiceContext`; one made with no turn running, spoken or typed, has it
land first, Continue going either way. What is held lives with the room, which
is kept open for it, and is lost where the app quits. See "How a session talks"
in `packages/entoli_app/lib/ui/voice/AGENTS.md`.
