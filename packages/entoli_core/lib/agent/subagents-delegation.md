# Sub-agents (the `task` and `send_message` tools)

See `subagents.md` for the section index. "Forking, running in the
background and the tools" are in `subagents-background.md`.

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
