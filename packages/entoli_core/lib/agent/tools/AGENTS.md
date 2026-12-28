# The tools

## Tools

**A tool is one class, and everything about it is in it** (`tools/`): its
name, description and schema, whether a turn is offered it, its spinner
label, what it adds to the system prompt, and what it does. `AgentTool` is
the base, every member a getter so a tool answers from a constant or works it
out (`bash`'s description reads whether the turn is one-shot,
`browser_upload`'s schema whether the user picks the files). A tool's file is
named after it, and a group that shares one subject — the browser's, the
plan's, the memory's — shares one file and, where it has one, a base class.

The offer — `ToolOffer`, the `ToolScope`s, the prompt's tool names and what an
agent's list picks: `packages/entoli_core/lib/agent/tools/tool-offer.md` — read
it when changing which tools a turn is offered. `bash(readonly)` and what it
refuses: `packages/entoli_core/lib/agent/tools/readonly-bash.md` — read it when
changing what a read-only agent may run.

**What a running tool may reach is `Turn`** (`tools/turn.dart`): the
workspaces and the shell, the gate (`approve`), the user (`answer`), the
collaborators a turn may or may not have been handed — a tool whose
collaborator is missing is not offered, so it reads its own with `!` — and
control (`cancelled`, `untilStopped`, `endTurn`, `perform`). **What a call is
blocked on is a `TurnAction`** (`model/turn_action.dart`): its call id, its
result, and the `CallControls` the user may use while it runs — stop it, or
move it to the background, which answers the call at once and lets the work
run on. One interface for a command and a sub-agent, so the card, the room and
the loop need not know which. `perform` registers the action for the turn,
reports its output as it prints, and lets a stop or a steer read now
(`SteerInbox.preempts` — a change asks the turn to read the box at the step it
is on) end the wait. `BuiltinAgent` is the one implementation: it keeps the
loop, the query and the session, and hands each call to its tool. A tool that
answers `batched` — `task` and `send_message`, today — gets a message's calls
to it together (`runAll`), after the message's other calls, so a fan-out is
the tool's business rather than the loop's.

**The gate is `ApprovalGate`** (`approval_gate.dart`), one per turn, holding
what is the turn's: the policy as the current call reads it and the directories
granted mid-turn. It hands a call's outcome back on a `GateOutcome` the caller
made — the result and what decided it — rather than on state any other call
could read. What a rule is matched against is the caller's to say: a subject (the path for the file tools, the URL for a
fetch) or the parse for a command.

Adding a tool is a class beside its kin and a line in the registry; where the
chat should show it differently, a `ToolUI` too (see "Activities, on screen" in
`packages/entoli_core/lib/transcript/AGENTS.md`). A name the chat draws lives
in `packages/entoli_core/lib/model`, beside what it is about, since the log
records it and the UI reads it.

One thing the prompt has to say explicitly, learned from watching a real model
fail: that a command only runs when the `bash` tool is called (a model shown a
fenced ```` ```echo foo``` ```` will imitate the fence and write the line as
prose, which does nothing). Finishing is native — the model just replies with
text and no tool call — so no marker instruction is needed.

A result too large to word in full — the `<persisted-output>` notice, the file
it is saved to and the limits, and `read`'s paging:
`packages/entoli_core/lib/agent/tools/large-results.md` — read it when changing
how a result is worded for the model.

Every tool call gets an answer, including the ones never run — after an abort,
for a tool that does not exist. A provider that sees a
`tool_use` with no matching result rejects the *next* turn, so padding them with
"this command was not executed" is what keeps the session usable.

`BuiltinSession` holds the conversation as the model sees it, per chat, for as
long as the app runs — which is the whole of its lifetime, so `resetSession` and
an empty one at the head of a turn are filled from the log through
`projectionOf`. In a room, a warm session no longer means a caught-up one:
**`BuiltinBackend._syncSession` is the one rule every participant catches up
by.** A dispatch's history is the room's thread ending before the prompt; the
span the log gained since the session's covered ids (`BuiltinSession.covered`,
the ids the conversation words) words onto the covered end — a gained message
at a time, each confirmed against the tail's next slice while the tail holds
out, the rest worded as one span and all the reads it batches — so nothing
words twice and the warm prefix stays a prefix. What the log no longer explains
— a rewind the explicit reset missed, a tail richer than the log (a checkpoint
that failed, an aborted turn's last second) — is re-worded **from the log
itself**: the store's records, replayed, never the caller's history, whose
stale copy is what a held session is there to win over. A held-warm session
with no history and a held one a wordless log cannot resolve against are both
left as they stand; the next dispatch syncs over whatever the log says then.
A rewind, a thread move and a compaction land on `resetSession`, which
drops every session the chat holds — each participant's next dispatch
refills from the full thread it is sent with, the room's catch-up of last
resort. Sessions are kept per chat, one per participant who has spoken
there. A resume
rebuilt its session over the interrupted reply, whose wording the continuation
carried past its covered id: the next confirm says so and fills whole once,
warm again after it. The projection words a message out of its own records
(the cwd note included), so a wording of a span is what a projection of the
whole span also builds, which is what makes the confirm-then-append
parity-honest.

## Background jobs

`background: true`, the job's log, the blocking job and how one ends:
`packages/entoli_core/lib/agent/tools/background-jobs.md` — read it when
changing them.

## Questions

`ask_user`, the typed answer and the panel:
`packages/entoli_core/lib/agent/tools/questions.md` — read it when changing
them.

## Web search (the `websearch` / `webfetch` tools)

Web search, `weather`, the browser fallback and a refused fetch:
`packages/entoli_core/lib/agent/tools/websearch.md` — read it when changing
them.

## The browser (the `browser_*` tools)

The browser's tools, gating, uploads, notes and signing in:
`packages/entoli_core/lib/agent/tools/browser.md` — read it when changing
them.

## Images (the `image_generation` tool)

Images, the layers and PDFs:
`packages/entoli_core/lib/agent/tools/images.md` — read it when changing
how a model is sent them.

## Skills (the `skill` tool)

`skill`, `skill_search`, customization and `create_skill`:
`packages/entoli_core/lib/agent/tools/skills.md` — read it when changing
them.

## The room's roster (the `list_participants` tool)

An omada turn carries the room's roster: `list_participants` answers each
member's handle (sigil on) and their description, from the project's agent
library — the same tier walk the composer's `@` menu serves. The turn's
Omada answer travels as `TurnSettings.omada`; the backend turns it into the
agent's `roomParticipants`, and non-null there is the one gate the tool
list and the dispatch share: a call where the turn holds no room finds
`unknownTool`. Read-only and instant, like `skill` — no approval, no
running label. Athena is always on it.

`end_turn` rides the same gate plus `mayDecline`, which the room sets where
the turn may decline its say: a handoff, or a say that named its answerer —
never one routed by default, nor a resumed turn (see "A say nobody else was
asked cannot be declined" in `packages/entoli_core/lib/model/room/AGENTS.md`).
Its call sets `_ended`, and the loop stops after that batch rather than asking
the model again — the follow-up step would be the reply the call declined to
write. See "The room and its participants" in
`packages/entoli_core/lib/model/room/AGENTS.md` for what a silent reply is.

## The plan (PLAN.md)

The `PLAN.md` file, its tools, `present_plan` and the lifecycle:
`packages/entoli_core/lib/agent/tools/plan.md` — read it when changing them.

## The task list (the `todo` tool)

`todo`, the list on the log, the stop nudge and the reminder:
`packages/entoli_core/lib/agent/tools/todo.md` — read it when changing them.
