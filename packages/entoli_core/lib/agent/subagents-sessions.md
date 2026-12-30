# Sub-sessions (the `start_session` tool)

See `subagents.md` for the section index.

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
