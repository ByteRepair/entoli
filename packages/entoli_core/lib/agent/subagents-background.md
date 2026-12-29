# Forking, running in the background and the tools

See `subagents.md` for the section index. What a sub-agent is, its seat and
`send_message` are in `subagents-delegation.md`.

## Forking, running in the background and the tools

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
  answer is a `SubAgentReport`; see "Hearing what was
  left running" in `subagents-reports.md`. A chat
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
