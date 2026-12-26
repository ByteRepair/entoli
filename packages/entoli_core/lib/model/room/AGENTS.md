# The room

## The room and its participants

A chat is a room, and `ChatRoom` is it. Every widget on the chat page
renders a fact about the room; none of them permits or refuses anything.

The room is plain Dart, in pieces that each answer one question, a file
each under `model/room/`:

- **`ChatRoom`** — who decides: what a say becomes (a steer, a turn now, a
  turn later), who answers it, and what follows when a turn ends. Its public
  methods are what is done to a conversation: the user's verbs, and what a
  sub-agent's caller asks of it.
- **`Turn`** — one participant's turn, from its reply opening to its true end.
  It hears the agent's events, writes them down, carries itself on from a
  failure that may pass, and ends when its `Sitting` is stopped (`Stop.abort`
  or `Stop.interrupt`).
  The room starts one and is told when it is over. `Turns` is the table of those
  in flight.
- **`Opening`** — a turn about to open, worked out from the conversation:
  who answers, what they have heard, and the records that start it.
- **`Floor`** — who has the floor next: a say lands on the log and waits
  here for its turn, and a finished reply hands the floor on at the settle.
  It is the room around **`Schedule`**, which is the order alone — the
  per-member FIFOs, the parked wave, the generation cap — with no I/O.
  `OmadaOrdering` carries the policy as two methods, `admits` and
  `waitsForWave`, rather than a scheduler per ordering. It holds the
  current **`Sitting`**; see "When a turn is over".
- **`Steers`** — what is said to a turn while it runs: offered to the
  turn it addresses, sent after it instead, taken back or removed.
- **`QueuedSays`** — what the user said that waits for a turn after the
  running ones: said into the running turn instead, taken back or removed.
- **`RoomReactions`** — a reaction made or taken back.
- **`TurnWaits`** — what waits on the user, an approval or an answer, for a
  running turn or for one of the conversation's sub-agents: listed and
  answered in the one place.
- **`CallNotes`** — what is kept about a call after its turn: an event that
  happened to it, and where the user moved its card.
- **`Roster`** — who is in the room and who a message addresses. It is the
  one place routing is decided: a direct chat is a roster of one.
- **`Agent`** — a participant that takes turns, over the repository's
  `sendPrompt` and `resumeTurn`.
- **`RoomView`** and **`RoomLog`** — the room on screen and on disk.
  `ChatViewState` changes only through the view, and every record goes
  through the log's one queue, so two turns never interleave lines.
  `isRunning` is not set by anyone: the view reads it off the turn table
  (`Turns`) on every state it shows, so it cannot disagree with the turns
  in flight. `steering` is `Steers`'s snapshot, deliberately: a turn
  empties its inbox before its reply shows what it took.
- **`Loading`** — the first read off disk, the one thing that says whether it
  is over. Whatever may be the first thing asked of a room waits on it: the
  room for what it decides, each piece for what it does, so a verb that only
  forwards awaits nothing. Three kinds do not wait. What acts on a turn in
  flight — a steer queued or taken back, an approval or a question answered,
  a stop — since a turn runs, so the chat is read. A stop held for a turn not
  begun (`stopAnswering`, `heldStops`), which reads no conversation. And
  `applyState` and `applyTitle`, which do nothing before the load, since it
  reads the same write off disk. A query, `reset` and `dispose` act on
  nothing read, and are outside the rule; a call's event (`CallNotes.event`)
  goes on the log at once and waits only to show it.
- **`RoomCommand`** — a `/skill` the room runs as code. `GoalChanges`,
  `PlanChanges` and `Compactions` are the three, each holding both moments a
  command has: sent, and a turn opening on it. Adding one is a class and its
  line in `ChatRoom._command`.
- **`TrackedWork`** — the base a chat's tracked work extends: the goal and the
  plan kinds share its verb dispatch (what a command does is the command's,
  `WorkCommand.onWork`), its record-after-a-message write, fold and answered
  row. **`TrackedWorks`** holds the two and wires each to the other, so the
  newest takes the chat over: a mark that starts work writes the other kind's
  clear in the same append. The room talks to it for both. See "Tracked
  work" in `packages/entoli_core/lib/model/goals.md`.
- **`ThreadChanges`**, **`Background`** — moving between threads; and what
  was left running, listed and told to the agent when it ends.
- **`Rewrites`** — the changes that replace the conversation whole (a
  thread step or deletion, a compaction's marker), and whether one is in
  flight: a thread change is refused meanwhile.
- **`Answers`**, **`HeldStops`**, **`Withdrawals`** — what `ask` callers
  have of the room, by the say they asked with: the answer they wait on, a
  stop held for a turn not begun, and the say taken back before its turn.
  `HeldStops` is what an asker has of them, to look for and to let go; the
  room keeps them in `StopHolds`.
- **`IntegrationAnswers`** — the user's answer to what an integration asked
  for, said as the app's notification.
- **`RoomHost`** and **`RoomSettings`** — what the room needs of whoever
  holds it: where its state goes and what it is told as turns come and go
  (naming the chat, the failure notification, auto-compact), and the
  settings it reads fresh at each use. `ChatController` is the host: a
  Riverpod `Notifier` that builds one room and implements `TurnDriver` over
  it. `SoloSettings` is a room of one.

A piece is named in the plural for the things it keeps or makes (`Turns`,
`Steers`, `Answers`, `HeldStops`, `Withdrawals`, `GoalChanges`, `PlanChanges`,
`Compactions`, `Rewrites`, `CallNotes`, `TurnWaits`, `RoomReactions`,
`IntegrationAnswers`, `ThreadChanges`), or in the singular for the one thing it
is (`Floor`, `Sitting`, `Opening`, `Loading`, `Background`).

The user is not a class: nothing in the room calls them. Their verbs are the
room's public methods, reached through `TurnDriver`.

**A sub-agent is a room too.** A room is built over a `ConversationRef`, a
chat's or one of its sub-agents', and `SubAgentRooms` holds one per sub-agent
with a host of its own. The registry is one library in a file per class —
`sub_agent_rooms.dart` and its parts `sub_agent.dart` (one sub-agent),
`sub_agent_children.dart` (a conversation's sub-agents at work),
`sub_agent_delegation.dart` (what one turn hands work to) and
`sub_agent_parent.dart` (whoever started a conversation) — parts because they
share the registry's private state. The host is a roster led by the sub-agent's
agent alone, no retries, no Omada, nobody watching. What it is asked arrives by
`ask`, which says a message the way `send` does (queued, or steered into a turn
under way) and completes with the `Answer`: the reply and how its turn ended.
Only a chat's room wakes for a report; a sub-agent's reads its inbox at its next
step. See "Sub-agents" in `packages/entoli_core/lib/agent/subagents.md`.

**A room is a list of participants.** A direct chat — Omada off, the
default — holds one: Athena (`athena`, a bundled agent like any other,
`assets/prompts/projects/default/agents/athena.md`). An Omada chat holds
every agent the project's library has, Athena among them. Nobody is special
to the room: every turn is a participant's, run under that participant's
file in a session of its own, and every reply names its author.

- **The user** speaks through `TurnDriver.send` — every way a trigger or a
  voice utterance speaks goes through the controller's `send` too, one path
  rather than one per caller. A trigger fire naming a member is a say like
  any other: the mention in its text is what routes it.
- **A say goes to the participants it names, or to the default route.**
  `Roster.mentioned` reads the agents the say's references name and keeps
  the ones in the room; where it keeps none — a say naming nobody, a `!`
  command, a callback — the say is the default route's, Athena today. So
  every say is addressed to someone, and `Message.addressees` always says
  who.
- **An `@mention` of an agent not in the room is a delegation.** The
  participant answering is told the user wants that agent to do the work,
  and hands it over with `task` — a sub-agent, headless and off the record,
  its output readable by its delegator alone. In a direct chat that is every
  mention but Athena's own. In an Omada chat every library agent is a
  participant, so mentions talk to members and none delegates; members may
  still call `task` for foreground sub-agents that stay their own.
- **What a participant may use is its own.** A participant's turn and a
  sub-agent's both run as the agent's `AgentDefinition`, so its `tools:` list
  holds in either role; see "Tools per agent" in
  `packages/entoli_core/lib/model/skills-and-agents.md`.

### The contract between direct and Omada chats

The two differ in who is in the room, and in nothing else the room decides.
**A direct chat** is the user and Athena: every say is hers, a reply naming
someone hands to no one (there is no one else), and a mention is a
delegation. **An Omada chat** adds the project's agents as participants: a
say naming members is answered by them, members hand off to each other by
mentioning one another in a reply, chain-capped, and a participant may
decline what it was handed with `end_turn` — never a say that reached it by
default. **Turning Omada off ends promotion for every turn
after it**, whatever the prompt names; what is already on the record stays —
history is fact. A regenerate answers the prompt again as it would be
routed now: by the agent it named while that agent is still in the room, by
the default route where it was deleted or Omada went off since. A reply is
carried on only by whoever wrote it, since carrying on appends to their
reply; one whose agent was deleted fails, saying so, and regenerating it is
the way on.

**The label is who spoke.** `Message.author` is stamped on every reply with
the participant the schedule routed the turn to, and nowhere else: never
where a participant merely used another agent's instructions, which would
put a name on a voice that was not theirs.

**The routing record rides the say.** `Message.addressees` is stamped where the
say is written — a fresh send as its turn opens (`Opening`), a say queued while
the room ran as it lands — with who the room resolved it to, sigils on. A
reply's is stamped on its `turnEnd` record when it closes `done` — its routing
is only known once its text is — and the handoff schedules off that stamp, not a
re-read of the text. A reply never addresses its own author: "hello @a, @b and
@me" was every member rescheduling itself. It is room data, not text:
`references` say what the text *named*, this says who the room sent it to, and a
member deleted from the library after the fact does not rewrite the room's past.
The wording half of it is the projection's, per viewer — see "The room's mail is
worded per viewer too" in
`packages/entoli_core/lib/model/projection.md` — and what
makes each participant's session current with it is the dispatch-time sync,
**`_syncSession`** (see "The agent loop": `BuiltinBackend._syncSession`, in
`packages/entoli_core/lib/agent/loop.md`).

**Logs from before Athena had a name** were brought forward by the 8.0.0
migration (`packages/entoli_core/lib/model/migrations.dart`): every reply with
no author became hers, every say with no addressees was addressed to her. The
sync protocol moved to 6 in the same release, so no older build's records reach
a newer one. Nothing reads the older shape.

**The room contract is My Team's note, not a per-turn overlay.** Every Omada
turn runs under `MyTeamProject`'s bundled note (`assets/prompts/projects/
my-team/system/instructions.md`): the room, the handles, `end_turn`, and that
every other participant's handle in a reply is handed a turn — worded once
for every participant. Each tells which one it is by the `You are @name`
line `participantInstructions` opens its prompt with. The project's own note
comes first where it ships one, and the user's instruction files are read on
top, the way they always are for a user project. A project's Omada answer
decides whether the note is there at all — a built-in's spec (`my-team` on,
everything else off), a user project's toggle — so flipping Omada off leaves
the next turn the plain prompt it had.

**The schedule is the room's order of speaking.** `Schedule.addPrompt` and
`addHandoff` put an item on each member's FIFO: a user prompt addressed by
its references, or a handoff — the reply that names them, one generation past
the turn that wrote it. `Schedule.dispatch` runs what the schedule holds,
asking the ordering's `admits` per item: **sequential** order
dispatches one item at a time — the mention list is the schedule, and what
follows dispatches at the settle it causes. **A member holds at most one
waiting handoff**: a later reply naming them replaces it — the later in the
thread kept, so the earlier is in the turn's history — rather than queueing
a second turn. Without that a room whose members all name each other fanned
out by the member count every wave, and the generation cap bounds depth, not
breadth (a three-member chat ran 85 turns under a cap of ten). **parallel**
order dispatches
one item per member at once, each FIFO's head, one turn per member still
standing, and the rest at the settles they cause; **relay** order keeps the
per-member rule and drops the wave barrier — the head of every FIFO whose
member has no turn in flight, dispatched while anything else runs. Either
way the item is off its FIFO before its turn opens, so a settle re-entering
finds the schedule behind it and not the item running.

**A handoff wave waits for the room to settle — in the wave orderings.** A
turn that finishes while a sibling is still speaking parks its reply
(`Schedule.park`); the settle the last sibling causes evaluates every reply
the wave finished, in finish order, against the cap read at dispatch. Relay
has no wave: a reply is evaluated the moment its turn is over, siblings
beside it notwithstanding, and what it names runs through the per-lane check
at dispatch — which is what "members start as soon as they are named" costs.
A generation is the dispatch wave an item belongs to — zero is the user's
own and uncapped, a handoff lands one past the turn that named it, and the
cap (`omadaMaxGenerations`, project override over app default) stops the
wave that would pass it. Under relay the finished turn's generation entry is
spent when its handoff is scheduled — waves overlap, so a wave's cleanup
cannot be the thing that retires the entry.

**A participant says nothing by calling `end_turn`, and silence is not a row.**
A reply is a message, and a model given only messages writes one — a thank-you,
an "all set" — that hands the room another turn; a text `pass` convention was
tried first and models wrote around it. The tool takes an optional `reason`,
ends the loop without another model call, and leaves the call on the log. A
reply that ended with it and wrote no text (`endedSilently`) names no one, so it
hands to no one; it is not drawn (`entriesOf`) and not worded into any other
participant's session, and it shows no running label. It does not clear what
siblings handed off — silence is nothing said, not a veto.

**A say nobody else was asked cannot be declined.** `end_turn` is offered
where the turn may decline its say, which the room decides as it opens the
turn (`Roster.byDefault`, carried to the backend as `mayDecline`): a handoff,
or a user's say that named its answerer, may be declined — the name may have
been incidental, and someone else is answering. A say that reached its
answerer by default — one naming nobody in the room, a command, a callback —
is the only answer the user will get, so the tool is not offered and silence
is not possible. The rule is the route's, not a name's: it holds whoever the
default route is. A resumed turn is carrying on a reply, never declining
one, and is not offered it either.

**A say is not refused: it steers, or it is queued.** See "Steering a turn"
below for the default. A queued say — `send(queue: true)`, the outlined button
beside Send or Alt+Enter, and every say no running turn can read — lands on the
log the moment it is said and takes its place in the schedule, which is the one
queue, and dispatches when the room settles. Until its turn opens it is drawn in
the tray above the composer, under the steers, and not in the conversation
(`ChatViewState.queued`, which `drawn` leaves out): the conversation is what has
happened, and the running reply stays its last row, the one the caret is on.
What the room says in its own name — a reaction, an answer to the app's request
— waits unseen. The composer names what is on
offer: an empty field while the agent speaks shows Stop; anything typed shows
Send, and the queue button beside it where the say would steer — the room's
`steers`, asked rather than copied, since only the room knows who is speaking.
Where the say lands after the settle already read the queue — the turn was
finishing while it was typed — the say dispatches itself rather than waiting for
a settle that already happened. A say whose members are named schedules them
through the same ordering anything else takes. Under relay the settle part of
that rule shrinks to the member's: a say dispatches while the room is still
busy, and the per-lane check is what keeps a say for a busy member on their
FIFO.

### Steering a turn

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
now queues (above), but the rule's shape is unchanged: `send` and every
driving verb it guards check `isRunning` and decide there — queue, dispatch,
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
call carried. It goes through `_prompt` like anything said, so it is on the log
as a user message and a reload words it the same; the bubble draws a user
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

## Automatic retry rounds

**A retryable failure is a blip the turn is carried on from, not an outcome.**
`ErrorEvent` says whether it was one — a connection that dropped, a provider
that hiccuped — and the turn answers by carrying itself on, the same
mechanism the Continue bar drives, up to the `turnRetries` setting (Off, or
1–10, default 5) with exponential backoff, 1s doubling to a 30s cap. The turn
stays `isRunning` across the rounds, the composer never flickers, and the
"Retrying (2/5) — connection lost" row is the existing `retry` view state doing
its job. When the rounds run out — or the failure was never retryable, a
rejected key or no model selected — the turn ends `TurnEnd.error` as it always
did, and the Continue bar is the way on.

The round is `Turn.carryOn`, which `resume()` calls too: there is
one carry-on mechanism, and a retry that built a second one would drift from
it the way every second copy here has drifted. The round re-opens the reply
**its own turn** was writing — passed by id — not "the last assistant
message": under overlapping turns (relay, a parallel fan-out) a sibling's
still-streaming reply can sit below, and resuming by position would re-open
the wrong recorder. The user-facing Continue keeps the last-reply rule, an
open chat with one unfinished reply being what it offers to carry on.
`turnDone` stays open across
the rounds — a trigger awaiting it, or a voice handover, gets one completion,
at the true end, not one per attempt. A stop — `abort` or `interrupt`
— ends the wait at once and is the turn's ending: the wait holds nothing.
One the user stopped is closed again as `aborted` after the failed round's
`error`, the last record standing, so a reload does not offer to carry on
what they ended. The policy is a `RetryPolicy` — the rounds and the wait
before each — read from `RoomSettings` at each failure; the wait is a
provider in the app (`retryBackoffProvider`), which is how a test holds a
round rather than betting on a clock.

Each failed round writes a `turnEnd error` record the next round's supersedes
— last wins, the same bargain parts make — and the recorder replaces a
*trailing* `ErrorPart` rather than adding another, so five rounds leave one
error block in the bubble, not five. Nothing follows an error in a round's
stream (it closes after the event), so trailing-only is the safe shape of that
supersede. The recovery case keeps the failed round's error part: resuming
appends to the reply, and the log has no deletion — the same shape a
user-pressed Continue has always left. The Retry button under a reply reads
the same shape from the other side: it shows when an `ErrorPart` is
*trailing*, since that is "the last round failed"; asking "is any error part
in the reply" showed the button under every turn a round had been carried on
from, whose stale errors stay in the parts.

**And when the rounds run out with nobody looking, the app says so.** A turn
that ends `TurnEnd.error` while the app is hidden (the `appHiddenProvider`,
written by the app root's lifecycle listener) posts a notification on the
"turns" Android channel through `ReminderAlarms.notify` — the same tap
machinery the trigger completions use, chat id on the content intent, so the
tap opens the chat through the existing `IncomingTriggerOpen` path. Gated on
`headless` being false, since a fired trigger's new chat is already notified
by the manager that ran it — a second notice would be a double. Not gated on
anything per-chat: the user said the failure is visible enough when they are
*in the app*, even on another chat. On every platform without a notification
route the port is the no-op it always was, and the failure waits visibly in
the chat.

Reminder turns auto-retry too — they drive the same controller — which is the
point: a transient blip no longer fails a scheduled task. `MirrorChatController`
is out of this entirely; it runs no turns locally.

