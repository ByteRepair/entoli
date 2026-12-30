# Sync mirroring notes

See `AGENTS.md` for the sync overview, the protocol and the framing layer.

## Mirroring a chat

`protocol.dart` is one freezed sealed union, `SyncMessage`, for everything two
Entolis say once the channel is up — so the dispatcher cannot forget an arm:
adding a message stops every switch over it compiling until it is handled. The
handshake and the `hello` either side of it are *not* in it; they run before
any application traffic and stay hand-rolled JSON beside it.

The serving side is driven by `ChatRepository.changes`, a broadcast stream of
`RepoEvent` — `Appended`, `StateChanged`, `MetaChanged`, `Moved`, `Deleted`.
The repository knows nothing about who listens, and nobody listening is the
ordinary case for every test that predates sync. `ChatMirroring.heard` fans
each one out to the peers subscribed to that chat. Deletions reach every peer
rather than only subscribers: one holding a mirror of something gone has to be
told even if it never opened the records. The log this serves is the chat's
own, not a store document, and the hub routes its arms here
(`SyncHub._featureFor`). A chat's settings are the `chatMeta` document, so a
`MetaChanged` offers that document to the chat's subscribers
(`SyncHost.shareChatMeta`) rather than sending a patch of its own.

`PairedChats.change` is the one door into a mirror: it looks the chat up, refuses a
peer talking about one it is not the home device for, and notifies. An arm
that did its own lookup could forget either. `SyncPeers.toSubscribers` is the
same consolidation the other way, for serving-side messages that go to
whoever follows a chat. Three arms loop `peers.live` themselves instead: a
deletion and the chat list, because both reach every peer rather than only
subscribers, and an append, because it pages through its records rather
than sending one message.

A chat created after the mirrors were told about the list would otherwise not
appear until a reconnect, so `ChatListing` holds the ids last sent and a
`StateChanged` naming one that is not in it re-sends the list. Ids rather than
a re-read per event: `saveState` runs several times a turn. **One listing is
read at a time**, each once the last has gone: two read at once could go out
oldest last, and the chat made between them would then be gone from the
peers' lists with nothing left to bring it back, its id already among those
sent.

The mirroring side keeps `MirrorChat`s **in RAM only** (a chat kept offline
has a copy on disk beside its mirror, below) — never under
`<dataDir>`, so never in a backup, and gone when the
process is. That is what makes a mirror safe on a borrowed device, and it is
also why a resume is a line count rather than a file: `chatOpen{fromLine}` asks
for the log from where this device got to, proving the records it holds by their
hash (`sharedHash`, as a `copyRequest` proves its copy's), and `chatSnapshot{fromLine, totalLines}` says where the
records that follow start and how many the log has. A reconnect therefore
costs the records added while it was away, not the whole conversation. A log
rewritten at home since, which no longer ends that prefix with the same record,
is sent from line 0, and the mirror drops what it held past `fromLine`. Both
fields are optional: an older home sends neither, and what it sends is then
all there is; an older mirror sends no hash, and is answered from the line it
asked, since it would splice a whole log onto what it holds. The snapshot also
carries the chat's `sm.json`, and every move after it arrives whole as
`cardStatesPatch`, so no diff (see "Cards" in
`packages/entoli_core/lib/transcript/AGENTS.md`).

A peer that goes away keeps its mirrors, marked stale. `ChatMirroring.peerGone` notifies in
both directions — the chats this device served them, and the ones it mirrors
from them — because a mirror's page has a banner to raise and nothing else
tells it the snapshot has stopped moving. `revoke` is the other end of that:
the row, the mirrors and the cached bytes all go with the device, since
`SyncPeers.publish` only fills gaps from the registry and would leave an unpaired
device listed, and online, until a restart.

`ChatState` and `ChatRecord` ride inside those messages, which is what
`build.yaml` is for: `explicit_to_json: true` globally, because a nested
freezed object left to `toJson`'s default comes out as a live instance rather
than a map, and a raw `_ChatState` in the payload is a cast failure on the far
side.

### A conversation does not fit in one frame

See `mirroring-content.md` — a message past a frame's maximum, the paged
snapshot and the download's progress.

### Attachments

See `mirroring-content.md` — resources as chunks, an attachment inside its
prompt, `SyncByteCache`, an artifact's zip and the plan.

### What a mirror looks like

`MirrorChatSource` (`packages/entoli_app/lib/app/chat/mirror_chat_source.dart`)
is deliberately its own source rather than an arm of the local room: that one
hits the local disk and wires appends into the repository, both of which are
exactly wrong for a chat whose home device is elsewhere. Records replay through
the same pure
`chatFrom`/`replayTree` a reload uses, so the page draws the log rather than a
second rendering of it.

A mirrored chat's page, online, has a composer and the
editing row like a local chat's, under a `MirrorStrip` naming the device ("On
<device>") — the one place the page names it, the title bar no longer does;
offline, the strip says so and `ViewOnlyBar` takes the composer's place over a
snapshot that has stopped moving. No expiry check. The same strip heads every page whose data is a paired
device's: a mirror's chat settings, a paired project's settings and its
memories, as `MirrorStrip.remote` ("On <device>") or offline while it is away. Which
strip a chat has is `ChatStrip`'s.

### A chat kept offline

See `mirroring-offline.md` — the kept copy and its `OfflineProject`,
`copyRequest` and `copyIndex`, what crosses and what does not, and what is
kept.

### Writing to a mirrored chat

See `mirroring-writes.md` — routing by chat id, a write waiting for its reply,
turn verbs, the remote workspace and what bumps `protocolVersion`.

### A paired device's project, while it is open

See `mirroring-projects.md` — the project switcher, `ProjectRef`, the followed
project's snapshot, library and memories, and starting a chat there.

### A sub-agent's transcript

A `task` drawer open on a mirror follows the sub-agent's transcript on the
home device (see "Following one while it runs" in
`packages/entoli_core/lib/agent/subagents.md`). `subAgentOpen{fromLine}` asks for
it, from a peer already following the chat; the home device puts the follow in
before it reads, so an append during the read arrives twice rather than not at
all, and answers with a `subAgentAppend` from that line — memory for a running
sub-agent, the file for a finished one. Every append after it goes to the peers
following that transcript, numbered as the feed numbered it, and
`growTranscript` on the mirror drops what it holds and re-opens on a gap.

Unlike a chat, a mirror says when it stops (`subAgentClose`): a running
sub-agent appends every second, to a drawer nobody has open any more. What
was received stays on the `MirrorChat`, in RAM like the rest of it, so
opening the drawer again resumes from the count held. These three made the
protocol 5; 13 renamed their `callId` to `agentId`, a sub-agent being named by
its id now that one answers more than one call.

### Requests and their reply

`promptSend`, `chatStart`, `memoryCall`, `projectCreate`, `projectDelete`,
`mcpSetup` and `dataWrite` carry a `requestId` and are
answered by one `reply`: `ok`, the chat a start made, the entries a memory call
read, whether a server set up from a mirror's card then wants a sign-in, and
the owner's reason where it refused a setting. Chat writes (`stateWrite`,
`retitle`, `chatDelete`) carry one too and are answered by a bare `ok` reply
(see "Writing to a mirrored chat").
`mcpSetup`, protocol 14, carries what that card took, secrets or a sign-in,
to the chat's device, from a peer following the chat only, and only for a
server that chat's project has (see "The agent adding one" in
`packages/entoli_core/lib/agent/mcp/AGENTS.md`). The asker waits through
`PeerRequests.reply`, so a device away or silent is a null after 30s and a
refusal is an answer at once rather than that wait. A home device's create
and delete list the projects again before replying, so the asker can select
what it made. A prompt that did not land says so in a snack bar
(`Undelivered`).
