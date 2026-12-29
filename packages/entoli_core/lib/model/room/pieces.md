# The room's pieces

See `AGENTS.md` for the section index.

## The room's pieces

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
