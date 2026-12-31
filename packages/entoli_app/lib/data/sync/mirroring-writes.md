# Sync mirroring: writing to a mirrored chat

See `AGENTS.md` for the sync overview, and "Mirroring a chat" in `mirroring.md`.
A paired device's projects are in `mirroring-projects.md`.

## Writing to a mirrored chat

**The repository routes by chat id.** `ChatRepository.remote` is the hub, set
in `attach`, and every read and write the UI makes about one chat — open,
state, meta, project, retitle, pin, delete — answers from the mirror or goes to
the home device when the id is one. So the chat settings page and the
sidebar's menu are the local ones, unchanged, and a mirror is never a branch in
them. The home device runs each write through its own repository, which is the
one place TTLs are anchored and files written.

**A write waits for its reply.** `ChatWrites` sends it with a request id and
returns when the `SyncReply` carrying that id comes back, after the `stateDiff`
or `chatDeleted` it caused, so a caller awaiting a save draws what the home
device wrote rather than what was asked for — and the save button's spinner is
the loading state. A chat's settings are its document, so `saveMeta` writes them
as `dataWrite`s at the chat's home origin (`SettingsRepo.writeAll`) and the
home device applies each to its own `meta.json` in the chat's document turn
(`ChatRepository.inDocumentTurn`), so a move or delete cannot cross it, then
reports it and offers the document back before answering. The id is what tells the answer from the state
changes a running turn broadcasts, which carry no id. The home device answers
a writer that does not follow the chat directly (`_answerWriter`), since those
messages go to subscribers only. A home device gone ends the wait with nothing
written, and a page reading a mirror whose device is away offers no writes at
all.

**Nothing to hold for these.** A paired device is the user's own. What the home
end does check is that the id is one of its chats (`_ours`) — a write naming any
other would create one — and it keeps the chat's id and project from its own
copy, since a move is not a state write. Moving is not routed: where to is a
project on the home device, which this device cannot list yet.

**Editing the conversation is a turn verb.** Edit, regenerate and the thread
arrows go through `TurnDriver` to the home device's `LocalChatHost`, taken
from a following device like a prompt, and the editing row shows while the
device is online. A thread change is computed from the conversation the home device's host
holds.

The model picker is left off a mirror's settings, since it offers this
device's providers.

**A mirror's files are read and edited on its home device.** The explorer
opens over a `RemoteWorkspace` (`remote_workspace.dart`), each of whose calls
crosses as a `WorkspaceCall` in a `SyncWorkspaceCall` and is run there on a
`ConfinedWorkspace`, the chat's own folder and nothing outside it. Nothing is
written on this device: what was read is held in memory, and Save pushes the
whole file and waits for the answer, so one that fails leaves the edit in the
editor. The page (`ChatWorkspacePage`) wears the chat's strip, and only reads
while the device is away. A case added to `WorkspaceCall` bumps the protocol,
as an arm of `SyncMessage` does.

**A file's text crosses apart from its call**, in the chunks an attachment
does, so other messages get through between them. `SharedWorkspaces` is both
ends. A read's `workspaceAnswer` says how many `textBytes` there are, and they
follow under the call's id. A save's call says how long its text is, and the
home device asks for it as the resource `.workspace/<call id>` only once the
path and the size have passed. Each side refuses a run longer than
`ConfinedWorkspace.defaultMaxFileBytes` (what a chat kept offline may come to)
or than it was told, and takes nothing that is not exactly as long. The text
is held in memory and the file written once all of it is there, so a link that
drops midway leaves the file as it was. A device's reads are run one at a time at
home, which keeps it to one in memory, and so are its changes, so a rename
does not overtake a save.

These messages made the protocol 2; the project messages, the control lock's
removal and splitting a message across frames made it 3; the LAN probe's
proof and the hello's list of addresses made it 4; `disconnect` made it 10;
`workspaceCall` made it 12; `chatStart`'s settings made it 15.
A build before them
drops the link on the first frame it cannot parse, or reads the first piece of
a large message as a whole one, so **adding, removing or renaming a
`SyncMessage` arm bumps `protocolVersion`**. The handshake agrees on the highest
version both devices speak, and a build sends only what the agreed version
carries; when a build can no longer speak an older version at all,
`minProtocolVersion` goes up with it and a device still on the old one is
refused with a mismatch.

