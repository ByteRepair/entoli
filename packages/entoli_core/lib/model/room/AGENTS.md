# The room

## The room and its participants

A chat is a room, and `ChatRoom` is it. Every widget on the chat page
renders a fact about the room; none of them permits or refuses anything.

See `packages/entoli_core/lib/model/room/pieces.md` — "The room's pieces". Read
it when changing how the room is put together or what a piece holds.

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
