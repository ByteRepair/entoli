# Sub-agents in detail

Background reports, sub-agents, their transcripts and sub-sessions. Read it
when changing the room, `Delegation`, sub-agent transcripts, background
reports or sub-sessions.

## Hearing what was left running

A job, a sub-agent sent off with `background: true` and a sub-session all
finish after the call that started them was answered. Each finish is a
`BackgroundReport` (`model/background_report.dart`), posted to the chat's
`ChatInbox`, which the backend holds per chat; the inbox is the one record of
what the agent has not heard, and nothing else keeps a list of its own.

A report is heard one of two ways, and only once. While a turn runs, the next
tool result carries every unheard report's `note` (`ToolResult.notes`, beside
the output rather than in it, since an answered question's output is data).
Between turns the room wakes the agent: on a report with no turn running, it
starts a turn whose prompt is the report's `notification`, a
`<system-notification>`, and marks it told. A report that lands while the last
reply is being written has no call after it, so once a turn is over and the
room quiet, the first unheard report wakes it the same way; a turn that was
stopped or failed wakes nothing, and the report waits for the next call or the
next turn that ends settled. The room does the same right after it loads,
which is how a sub-session's report reaches a parent nobody had open.

**What was stopped wakes nobody**: a job stopped, a sub-agent stopped, a
sub-session whose turn was aborted. Whoever stopped it knows — the agent
stopping one by its own `stop`, the user by their own hand — so its
`notification` is null and the agent hears of a stop the user made only as a
note on its next tool result. Nor does a sub-session's turn the user drove: the
agent did not ask for it, and hears it at its next step. One report is one wake, so a watcher that keeps dying
cannot loop. Two conversations, or an agent and its own background work, can
still wake each other, so reports start at most `Background.maxWakesInARow` (25)
turns before the user says something, counted off the log (`MessageSender.app`
on each wake's prompt) so a room let go and opened again counts on; past it a report waits, read at the next
step of the turn the user starts. The chat draws the wake's prompt as the app's note, not the
user's; see "When a turn is over" in
`packages/entoli_core/lib/model/room/AGENTS.md`.

The agent has no tool to wait with. Polling for a background sub-agent or
session would spend turns on nothing; being woken is the whole of waiting.

## Sub-agents (the `task` and `send_message` tools)

In the room's terms (see "The room and its participants" in
`packages/entoli_core/lib/model/room/AGENTS.md`), a `task` call has the
**answering participant schedule delegated turns**: each sub-agent is a
participant with the full per-participant shape — its own `BuiltinSession`,
its own transcript, revived through `projectionOf` — and what makes it sub is
the reply route: its events never reach the controller that writes
`conv.jsonl`, so it cannot address the room. In an Omada-on project a
mentioned member is promoted to address the room directly, while `task` stays
available to members for sub-agents that do not join the room; those are
foreground and scoped to the member that started them, with `background`,
`send_message` and `start_session` withheld because the room shares one inbox.
The room contract is My Team's note
(`assets/prompts/projects/my-team/system/instructions.md`); see "The room
contract is My Team's note" in `packages/entoli_core/lib/model/room/AGENTS.md`.

**A sub-agent is a conversation, run by the same room as a chat.** A turn is
addressed by a `ConversationRef` (`model/conversation_ref.dart`): a chat, or
one of its sub-agents by id. The backend keys its sessions, its controllers and
its running turns by it, and `SubAgentRooms` (`model/room/sub_agent_rooms.dart`)
holds a `ChatRoom` for each sub-agent, the one class a chat's page uses, with
a host that answers as the sub-agent's agent alone and that nobody watches.
So a sub-agent's turn is queued, steered, stopped, recorded and carried on
by exactly the code a chat's is, and nothing about a turn exists twice.

**Where a turn sits is the one difference.** `TurnSeat` (`turn_seat.dart`)
is that difference, sealed: a `ChatSeat` has the user beside it, a
`SubAgentSeat` does not, so it has no `ask_user` (nobody answers) and no
`start_session` (a chat is the user's), and runs over one-shot commands, with
no memory, instruction files, goal, profile, triggers or background jobs. It
shares the parent's shell, workspace and approve mode, and its model unless its
agent names a preferred LLM: a command it
asks about is a banner in the chat, naming it (`ToolApproval.asker`), which
the chat's `ChatSubAgents.approvals` carries up from every depth, as Claude
Code surfaces a sub-agent's permission prompt in the main session.

**Sub-agents nest**, as in Claude Code, as deep as Settings > LLMs >
Sub-Agent Spawn Max Depth (`subAgentMaxDepth`, 3 by default, Claude Code's
`CLAUDE_CODE_MAX_SUBAGENT_SPAWN_DEPTH`): a chat's own are depth 1, and one at
the limit has no `task`; an agent whose file has a `tools:` list has none at
any depth, since one it started would run past that list. A
`ConversationRef` is the path of ids down to a sub-agent, and each
conversation's `ChatSubAgents` holds its own children; a transcript stays
`subagents/<id>.jsonl` whatever the depth, so a conversation reaches only the
ids it started (a `task` in its history, or one this run) and never a
sibling's. **Only a chat's sub-agents run in the background**, outside an
Omada room: a nested one's report would reach a sub-agent that may have
finished and has nobody to wake, so below the chat `background` is not
offered, and a room's members share one inbox. `send_message` to
`parent` posts a `ParentMessage` to the parent's inbox and goes on working;
the parent hears it at its next step, which for one waiting on the call is
once it returns, and the prompt says so. One `Delegation` class serves every
conversation; what differs is the parent, a `_ParentAgent` or a
`_ParentSession`.

**A call waits on the sub-agent through a handle.** `Delegation.start` and
`message` answer a `TurnAction` the tool `perform`s: the sub-agent is started
once, and what the call answers with depends on whether the caller is still
waiting. `background: true` answers at once with `startedInBackground`
(`ShellResult.backgrounded`, as a job's is), and `background()` on the handle
moves a call still waiting the same way — the answer already under way is
reported to the inbox when it lands, and the turn's stop no longer reaches it.
The `RunningSubAgent` the chat lists says which it is from that outcome, not
from what the call asked for, and carrying a call on after a restart
(`_askAgain`) reads `ToolResult.backgrounded` off the log for the same reason:
a foreground call promoted midway is carried on as one in the background.

A sub-agent's id is the id of the `task` call that started it, and the
result says it. `send_message` to that id says something to it, as a user
message named after the call and addressed to its agent (`ChatRoom.ask`). An
idle one answers it over its own transcript, so it has everything it said
before in front of it, and its answer is the call's result. One still working
is steered: it reads the message at its next step, the call is answered at
once, and what it says back reaches the parent as a `SubAgentReport`. A
sub-agent whose room is gone (the app restarted) is found again by its
transcript. One the conversation never started fails with the ids it did.

Its answer is the call's result only where its turn finished: one stopped,
out of steps, interrupted or failed is a failed result that says so, with
what it had said by then (`Answer.resultFor`). A message read by a turn
already under way is answered by that turn, so only the original call
reports it; one that missed the turn opens its own and reports that.

A sub-agent compacts between its turns as a chat does, through the same
`ChatRoom.compactIfFull` a chat's controller calls, past the same Auto Compact
share of its chat's window (`ChatRepository.fillsContext`), read off its last
reply's context; its next turn waits for the summary to land.

Two options on `task`, separate questions:

- **`fork`**: fresh or forked is what the sub-agent starts from. Fresh, the
  prompt is its whole task. Forked, its transcript opens on the parent's
  conversation up to the message that started this turn (`forkOf`): the reply
  under way is left out, since it ends in the very call that forks and a copy
  would have to answer it, and what the parent found in it is what the prompt
  is for. The parent's replies reach the fork labelled as the parent's, so it
  never reads another agent's words as its own. The last compaction whose
  boundary it copies comes with it (`forkRecords`), so a fork of a long
  chat is read as short as the chat.
- **`background`**: whether the call waits. In the background the call is
  answered at once with the sub-agent's id, the sub-agent works on past the
  turn (the turn's stop leaves it, being the chat's, not the turn's), and its
  answer is a `SubAgentReport`; see "Hearing what was left running". A chat
  runs at most that same cap of them at once (`SubAgentRooms.maxInBackground`,
  a `FifoLimit` per chat, the one `RateLimitGate` takes turns in too), the rest
  waiting their turn: a batch's cap bounds only what it waits on. A wait is
  per call, and one sub-agent's background asks run one after another
  (`_SubAgent.inTurn`), so one asked again while it waits answers each in its
  own turn rather than the second steering the first. One waiting is listed
  and stoppable like one at work, and stopped, it never runs, reports that it
  was stopped, and its log says so (`ChatRoom.withdraw`: the prompt
  written as taken back before its turn, which neither the model nor the page
  reads, or a cut-off answer closed as aborted), so no later launch asks it. One the app's going left unfinished is
  carried on as its chat's room opens (`ChatSubAgents.carryOnBackground`): a
  `task` call answered as started in the background whose transcript ends
  open resumes its turn, one still waiting for a place, never asked, is asked
  again as the agent its call named, and either
  reports as it would have. A call the conversation still
  owes an answer is left to the turn carrying that call on
  (`Delegation.resume`), so nothing is carried on twice: the app's going
  answers no waited-on `task` or `send_message` call, so Continue finds it
  open: an interrupt — the app going, or voice mode taking the chat over —
  stops its turn under `ChatSubAgents.interrupting`, so the turn's cancel
  interrupts the sub-agents it waits on rather than stopping them, and the
  room drops their results once the turn is interrupted. A sub-agent asked
  for but not yet at work is stopped too: one the turn has not asked yet is
  never asked, one waiting on its own compaction, or behind another call's
  turn, stops waiting and is never asked, and one whose turn is still
  starting is stopped as it starts, before its model is called
  (`ChatRoom.stopAnswering`, held by the say that turn answers, so a turn
  queued ahead of it is left alone); the stop returns once each of them has.
  The agent is cancelled before they answer, so what background work reported
  stays unheard for the next turn rather than riding a result that is
  dropped. One that finished just as the turn was cut off answers the call
  carried on with what it said. A report posted but not yet heard outlives
  the app: `ChatInboxes` keeps each chat's unheard ones in its `inbox.json`
  (what each says, and whether it wakes, as a `KeptReport`), written as they
  are posted and heard, read back as a conversation of the chat is opened,
  before its room asks after them. The launch opens each chat a kept report
  would wake (`ChatRepository.chatsOwedAWake`), as nothing else would; the
  file is this device's, never synced, and a mirror reads none. A chat whose
  turn was cut off is not woken: the wake would end that turn, so the report
  waits for the one Continue carries on. One whose turn ended on an error is
  woken by the next report, and one that reached the step limit as any other.

The tools reach the rooms through `Delegation` (`model/delegation.dart`), the
port a turn holds: the tools sit below the loop, and a sub-agent's room drives
that loop again, so the backend is handed a `DelegationFactory` that `main`
binds to the rooms. The ones at work are each conversation's `ChatSubAgents`,
which outlive the turn so a background one stays listed and stoppable; the
room reads its `running` the way it reads the jobs, and `RunningStrip` draws
them as pills. A turn's stop stops the ones it is waiting on, and the agent
stops one it no longer needs with `stop`, as the user's pill does.
`DelegationTool` (`tools/delegation_tools.dart`) is what `task`,
`send_message` and `start_session` share: a batch runs concurrently, capped by
`BuiltinOptions.maxConcurrentSubAgents` (8 by default — deep-research can fan
out to 75, and 8 keeps provider rate limits in view), and the results are
answered in the calls' order, so they pair up with the calls.

Non-delegation calls in the same message run first, in order, so a command
before the fan-out is done before it starts and one after waits for it. The
alternative — interleaving a sub-agent with a command it might depend on —
would race the two.

An answer is read off the recorded message when the run ends rather than
collected from the deltas as they stream, so one carried on after an
interruption answers with both halves, which is what the call that asked for
it is owed. See "One accumulation" in `packages/entoli_core/lib/model/projection.md`.

### Their own transcripts

A sub-agent writes one, at `<chat>/subagents/<id>.jsonl`, and it is a
`ChatRecord` log exactly like `conv.jsonl`. That is the whole design: `replay`
reads it, `projectionOf` puts it back in front of a model, and a missing
`turnEnd` means what it means anywhere else.

Each exchange is two messages: what it was asked, a user message addressed to
the `@agent`, and its answer, authored by it and named after the call it
answers — the `task` call, or a `send_message` one. So the parent's log and
the transcript pair up by call id with nothing written down to pair them
(`exchangeIn`), and the projection is the sub-agent's own (`viewer` is its
name). A fork's transcript opens with the copied conversation. A transcript
from before follow-ups is one unauthored message named after the `task` call;
it reads the same way, an unauthored reply being the viewer's own.

It is written by the sub-agent's room, through
`ChatRepository.appendTo(ref, ...)`, the call a chat's room writes `conv.jsonl`
with; a sub-agent's state is its transcript, so there is no `state.json` for
one.

### Following one while it runs

The `task` drawer draws the transcript, and it follows the records the log
already writes rather than a second stream of events. `appendTo` appends
into the repository's `SubAgentFeed` as it writes the file: the feed
holds a running transcript in memory, seeded from disk for one being carried
on, and announces each append numbered by where it starts, as
`subAgentAppends`, which the drawer and the sync hub
both listen to; a run whose log has closed is let go and read off the file
from then on (`ChatStore.readSubAgentRecords`).

**The number is the whole of the consistency.** A reader takes a snapshot
and subscribes at two moments, and a broadcast stream delivers later than it
is written to, so an append can arrive that the snapshot already holds, or
one can be missed. `growTranscript` skips the first and calls the second a
gap, and the reader reads again. Nothing tries to make the two moments one.

The cadence is the recorder's checkpoint, a second, since that is when a
record is written. The drawer is following the log, not the tokens.

### Carrying one on

`BuiltinBackend._reviveSubAgents` runs before the resumed session is built. A
`task` or `send_message` call in the interrupted reply whose result never
landed is answered by `Delegation.resume`: the sub-agent's room carries its
own cut-off reply on (`ChatRoom.resume`), which is the user's Continue one
level down, so there is one mechanism and not two. Only where the
transcript's last message is that call's answer: a follow-up that never
started has nothing to carry on.

**Nothing asks, and nobody is told.** "Carrying on an interrupted turn" says
nothing resumes on its own and the three routes out are the user's — that is
about the top of the conversation, which is theirs. A sub-agent is machinery
inside a turn they have already said to continue, so reviving one needs no
button, no tool argument and no prompt telling the model the mechanism exists.
Reviving is also what makes the resumed turn honest: a fan-out of 75 that lost
five keeps the seventy that finished.

The revived results go out as ordinary `ToolResultEvent`s before the agent's own
events, so the reply on screen and the records in `conv.jsonl` both gain them
through the path every other result takes. They are folded into the history
first, so the session is projected from a conversation that already has them
rather than patched afterwards. What background work reported while the turn was cut
off rides the last of them as notes, as it would any call's result.

A call with no transcript is left alone. It never started, so there is nothing
to carry on and the projection's "this was interrupted" is the honest answer —
which is also why the two have to stay side by side.

## Sub-sessions (the `start_session` tool)

A sub-agent is a worker inside a turn; a **sub-session** is a chat of its own
that the agent starts for a piece of work the user may want to open, steer and
keep: an ordinary chat whose `ChatState.parent` names the chat that started
it, drawn inside that chat's row in the sidebar (see
`packages/entoli_app/lib/ui/sidebar/AGENTS.md`). Being a chat, it runs as any
does, with the user free to say something in it.

`start_session` takes a title, a prompt and `fork`, which copies the parent's
conversation in the way a forked sub-agent's is (`ChatRepository.forkInto`,
its attachments saved again under the new chat's `resources/`). What it copies
is the conversation the turn read, in memory, not the log, which a say queued
during the turn has already moved on. The call is
answered as soon as the chat exists.

What the parent says there is worded as the app speaking for it
(`fromParentAgent`, a system notification), so the session's model and its
user can tell it from the user's own words and a `!` in it is never run as
the user's command, and the message says who said it
(`Message.sender`, `MessageSender.parentAgent`), which is what the room reads. How each turn there ended is a `SessionReport` in the
parent's inbox, posted by the sub-session's own room (`ChatRoom._tellParent`),
since only the room knows how a turn ended: a reply cut off by a stop still
answers the ask. A turn the parent opened or steered, read off the log so it
holds after a restart, wakes it; a wake turn there (`MessageSender.app`) is
whoever's said what it carries on, and the parent's room is opened to hear it; a turn
the user drove there is noted without waking, heard at the parent's next
step. The report goes through `RoomHost.report`, the one way any room
reports (`SubAgentRooms.report`), which opens the chat it wakes and posts
nothing to a chat that is gone: deleting a chat closes its inboxes before
its turns are aborted (`ChatInboxes.closeChat`), so what the abort cuts off
reaches nobody. Starting one is asked for as a command is
(`ApprovalGate.decide` under the chat's approve mode and rules), since it is
a chat of the user's that runs turns of its own; and what the parent says
there names no member or skill (`composeUserPrompt` reads references off
the user's own words alone).

**What a sub-agent can do, a sub-session can, the same way**: a sub-agent
and a side session are one idea at two sizes. A
message to one goes through its room's `ChatRoom.ask` (`SessionChats`, bound
in `AppSession` to the chats' controllers), so a sub-session at work reads it
at its next step as a sub-agent does, and an idle one runs a turn on it;
`stop` stops either, a sub-session as its stop button does. It can
`send_message` to `parent`: its turn's settings carry the chat that started
it (`TurnSettings.parentChat`), and the message reaches that chat as the same
`ParentMessage` a sub-agent's does, worded by who sent it. A fork of either is
offered exactly what a fresh one is. Sessions go one level down: a
sub-session starts none of its own, so the sidebar's chat-in-a-chat is the
whole of the shape. `sub_agent_test.dart` holds all of this over real rooms.

The tools reach this through `SubSessions` on the turn's `Delegation`, which
`ChildSessions` implements over the repository and `SessionChats`; it is
bound in
`AppSession`, since only the app holds the chats' controllers. A sub-agent has
no `start_session`.
