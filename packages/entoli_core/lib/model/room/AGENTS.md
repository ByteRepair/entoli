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
  current **`Sitting`**; see "When a turn is over" in `turns.md`.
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
  settings it reads fresh at each use. `LocalChatHost` is the host: it builds
  one room and implements `RoomHost` and `HostedChat` over it. `SoloSettings`
  is a room of one.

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

The room's rules are in the topic files beside this one. Each section below
keeps its name and names the subsections it holds.

## The contract between direct and Omada chats

See `packages/entoli_core/lib/model/room/contract.md` — "The contract between
direct and Omada chats", "The label is who spoke", "The routing record rides
the say", "Logs from before Athena had a name", "The room contract is My
Team's note, not a per-turn overlay", "The schedule is the room's order of
speaking", "A handoff wave waits for the room to settle — in the wave
orderings", "A participant says nothing by calling `end_turn`, and silence is
not a row", "A say nobody else was asked cannot be declined" and "A say is not
refused: it steers, or it is queued". Read it when changing how a say is
routed, scheduled or declined.

## Steering a turn

See `packages/entoli_core/lib/model/room/steering.md` — "Steering a turn",
"Send over a running turn steers it", "Inside the reply, not a message of its
own", "What the turn never reads is queued after it", "The tray is one group,
framed as the task strip is", "A steered say can be read at the step the turn
is on now", "A steer's row offers four things", "What a call offers is in the
view, not the host", "Abort stops the room whole", "Attribution rides the turn
that asked for it", "The lock is the room's rule, decided once", "The room's
phase is one answer, not a combination" and "A spoken exchange is the one
reply no turn makes". Read it when changing what becomes of a say made over a
running turn: the `SteerInbox`, the tray, the queued says, `roomPhase` or a
stop of the room whole.

## When a turn is over

See `packages/entoli_core/lib/model/room/turns.md` — "When a turn is over", "A
stop ends the sitting, whenever it lands", "A failure drops what waited, and
the room goes on", "Whoever asked hears, whichever way it went", "What was
left running can start the next turn" and "A turn's opener can carry a note
from the app". Read it when changing how a turn closes: the `turnEnd` drain,
the `Sitting` a stop ends, `Answers` and `Background`'s wake.

## Automatic retry rounds

See `packages/entoli_core/lib/model/room/retries.md` — "Automatic retry
rounds", "A retryable failure is a blip the turn is carried on from, not an
outcome" and "And when the rounds run out with nobody looking, the app says
so". Read it when changing how a retryable failure is carried on: the
`RetryPolicy`, the backoff and the notification when the app is hidden.
