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
own, not a store document: `ChatMirroring` is the replicator the `chatLog`
namespace names, and the hub routes that namespace's arms here by the table in
`sync_feature.dart`. A chat's settings are the `chatMeta` document, so a
`MetaChanged` asks the hub to offer that document (`SyncHost.shareSettings`)
rather than sending a patch of its own.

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

A data channel refuses a message past its negotiated maximum — 64KB on the
smallest peers — and a `conv.jsonl` of any age is far past it: the chats this
was first run against were 74KB, 256KB and 485KB, and every one of them
mirrored as an empty chat. `SecureChannel` answers that once, for every
message: one past `pieceBytes` (48KB) goes as consecutive frames with the
`continued` bit (0x80) in the leading byte of all but the last, and the far end
joins them before handing the message up — see "The framing layer" in
`AGENTS.md`. Above the framing only a snapshot's records are paged, 64 to a
`recordAppend`, so that the mirror can say how far it has got: `MirrorChat`
counts what it holds against `totalLines`, `PairedChats.loads` publishes the
percentage, and the strip says "Downloading" while the page shows a spinner
rather than an empty chat. The conversation itself is not redrawn until the
last page is here: each page would replay a log longer than the last. The
snapshot and every piece are queued in one go, so no append a turn makes
meanwhile lands between them. A project's library is one `projectPrompts`, and
a prompt's attachments ride inside it.

### Attachments

An attachment's bytes are requested by `resourceRequest{id}` and answered by a
run of `resourceChunk{id, bytesB64, done}` — base64 inside ordinary control
frames, 32KB of source bytes each — not for the frame limit, which the
framing takes care of, but so a file is never one base64 string at either end.
Correlation stays trivial and every frame rides the same secretstream as the
rest of the traffic. A resource that is not there
answers with an empty final chunk, so the asking side gets a null rather than a
hang.

**The other way, an attachment rides inside its prompt.** A mirror's `send`
puts each attachment's bytes in `promptSend`'s (or `chatStart`'s) `files`,
base64; the home device hands them to its own `LocalChatHost.send`, which
saves them under the chat as a local attachment would be. It used to send them
ahead as unrequested chunks, which needed a per-peer holding area, a way to
say some never came, and a cleanup for those never claimed — all for a case an
ordered, reliable channel does not have.

`SyncByteCache` holds what came back, bounded at 64MB of bytes rather than a
count of entries — an image-heavy conversation is where the megabytes are. It
belongs to `PairedChats` rather than to the page that shows them, so a mirror
being dropped takes its bytes with it. A drop stamps the chat or resource it
names, so a fetch that started before it puts nothing back.

**An artifact rides the same channel as one zip.** An artifact's files live
under the home device's `artifacts/`, so opening one on a mirror asks for a
synthetic resource name built from the artifact id under `.artifacts/` — a
name containing a `/`, which `resourceName` can never produce,
so a user attachment cannot land in the namespace by accident — and is
answered with `readArtifactZip`, the whole directory as one archive. No new
`SyncMessage`: old builds never ask, and a new build against an old peer gets
the empty-chunk "not there" answer. On the far side `unzipRemoteArtifact`
writes the zip to a temp directory and every platform viewer is the one the
local artifact already had. A re-publish invalidates the fetched zip the
moment its record lands: the mirror sees it as the record naming the
artifact again, drops the cache entry, and announces it on
`SyncHub.artifactRepublished`. `MirroredArtifacts` runs each artifact's open
and refresh in order: an announcement refetches an artifact that is mounted
on the local `ArtifactServer` and remounts it, bumping its revision so an open
page reloads; one that is not mounted is left for the next open to fetch. A
reconnect announces an artifact whose zip is missing from the cache again, so
a refresh that failed before the drop is retried.

**The plan rides it too, and is never cached.** A mirror's plan card and plan
page ask for `.plan/PLAN.md`, answered with the chat's `PLAN.md` read out of
the home device's workspace (`ChatRepository.readPlan`). Same reasoning as the
artifact: a `/` no attachment name can hold, no new `SyncMessage`, and an old
home device answers it as an attachment it does not have — null, which the
card says it could not read. Unlike an artifact it goes around
`SyncByteCache`: the file changes with every task ticked, and `planProvider`
asks again only when `planRevision` says it may have, so a cache would only
be a stale answer to a question asked because the old one was stale.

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

**A chat has one home device, and only that device merges.** A kept chat's
copy is an ordinary chat on disk, in an `OfflineProject`: one for each of the
home device's projects, which `AppConfig.projectDir` places at
`sync/offline/<device>/projects/<project>`, so the store, the room and the tools run it like any
other, while no list names it and no backup carries it. `OfflineCopies`
(`offline_copies.dart`) is the keeping device's half and `OfflineHome`
(`offline_home.dart`) the home's; `OfflineChats` is the two together, and both
reach the hub through `OfflineLink`.

**Which one the chat is, the mirror or the copy, is `OfflineCopies.inUse`**: the
copy while its device is away, and until what was done to it has been merged.
The hub's `RemoteChats` then answers null for it, so the repository reads and
writes the disk, and `RemoteChatEntry.local` has `deviceChatProvider`
(`packages/entoli_app/lib/app/devices/chat.dart`) say the same to the UI: a
`CopiedChat`, which runs here as a `LocalChat` does, rather than a
`MirroredChat`. Neither may be moved or shared here, which is `livesHere`. A
mirror opened with nothing held starts from what the copy shares with its home
(`OfflineCopies.sharedLog`, the first `lines` of its log), so following a kept
chat costs what was added since rather than the whole conversation again.

One exchange does everything: `copyRequest` carries what changed here since
the two last agreed, the home device fetches those files and merges them, and
`copyIndex` is the chat as it now has it, from which the copy takes what
differs. `copyStale` is the home saying to ask again. A lost answer is asked
for again, so every step is safe to repeat. Neither message is awaited in
`_dispatch`: both wait on the peer's chunks, behind them in the same queue. A
turn on either end is let finish first, and one that starts while a request is
out has it made again. A sub-agent's turn counts (`RemoteTurnDriver.isBusy`),
the background's too: it writes under the chat, which a copy taken meanwhile
would tear, so a long watcher in the background holds the copy back until it
ends or is stopped.

**While its files cross, the strip says how far they have got**
(`CopyTransfers`), in bytes: down to the keeping device, or back up from it.
A `copyIndex` gives the files' `sizes`, an optional field and so no protocol
bump; where it is missing, each file counts the same.

- **The log** crosses as the records past the line the two agree to, as a
  mirror's does; the hash of those before it goes along, and one that does not
  match has all of it sent.
- **The conversation** is `ChatMerge`; see "Merging two logs" in
  `packages/entoli_core/lib/model/conversation-log.md`.
- **The files** are `ChatFiles`: the chat's own, and its workspace less
  version control's directories. One changed on both sides is kept both ways,
  the copy's as `name (conflict <hash>)`. An execute bit does not cross.
- **The settings**, the chat's and its project's, cross as the `everyDevice`
  fields of their documents, key by key with the stamp each last changed at
  (`ChatRepository.metaFields`/`mergeMeta` and `projectFields`/
  `mergeProjectSettings`): the later change wins and, on the same instant, the
  home device's stands. A `thisDevice` key — what commands may touch, the
  sandbox, the approval mode — is not offered, so it stays each device's own.
  The project's settings page writes the copy's while that device is away.
- **A project's instructions** are its home's, taken whole with each
  `copyIndex`: what a copy does to them is gone at the next.
- **What else a project has** does not cross: its skills and agents, and its
  memories, which a copy keeping its own starts empty. A copy's turns are told
  so, and what else is missing, by `offline-copy.md` (`offlineCopyNote`), and
  are not offered the trigger tools, whose triggers would fire here.
- **A file home cannot write** (`copyIndex.refused`) stays the copy's alone
  until it changes, and holds nothing else up. A copy with one is not dropped
  where the chat is no longer to be kept, or has moved.
- **A chat with the id of one of this device's own**, as after restoring the
  other's backup, is not kept.
- **A chat moved to another project** there is kept anew in that one's.
- **A deletion** on either side is the chat's, whatever the other added; one
  made here while the home was away is kept in the ledger until it has heard.

A chat is kept where its `keepOffline` says so; unset, where the keeping
device's `keepChatsOffline` does and it comes to 50 MB or less, which the home
device, having the files, is the one to check.

A built-in project says whether its chats are kept (`keepsOffline`): not
Anonymous's. A data channel holding
16 MB unsent is closed by libwebrtc, which is why `ByteRtcChannel` waits for
it to drain.

### Writing to a mirrored chat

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
home device applies each to its own `meta.json`, reports it and offers the
document back before answering. The id is what tells the answer from the state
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

**A paired device's projects are in the project switcher**, named
`Device · project` — and a device's default project is the device's name
alone, since the local default has no name either and this would be the one
place in the app that invented one. Picking one lists that device's chats in
that project, headed as this device's are from the home device's `updatedAt` in
the `ChatState`.

**A project is a `ProjectRef`: a device and a name, the device null for this
one.** `work` on a laptop and `work` on a phone are different directories that
happen to share a name; folding them into one entry would put two
conversations under a heading that is true of neither. `selectedProjectProvider`
holds one, so there is one selection rather than a local one and a remote one
beside it, and it is where a new chat goes on whichever device that is, unless
the new-chat screen chose another device's copy of the same project
(`NewChatSession.place`). Paths
are still built from the name alone, and only for this device's: `AppConfig`
and the other `String? project` parameters are about this disk, and nothing
remote ever becomes one.

What can be read and done in a project is `Project`
(`packages/entoli_app/lib/app/devices/`), a `LocalProject` or a `PeerProject`,
over the `Device` it is on. `projectProvider(ref)` is the one place that asks
which device, so a page is written once against `Project` and asks it what it
can do.

The welcome and `chatsChanged` name the home device's projects (`projects`,
the user's; the default and the built-ins are on every device), so a connected
device offers all of them whether or not anything of it is mirrored, and which run
Omada there (`omadaProjects`), so a paired device's badge is styled by its own
answer rather than by a local project that shares the name. A project made or
deleted is a `ProjectsChanged` from the repository, which sends the list again;
a deletion's chats leave in that list rather than as a `chatDeleted` each.

### A paired device's project, while it is open

**Streamed, not cached.** `remoteProjectProvider(ref)` follows a project
(`projectOpen`) while something watches it and closes it when the last watcher
goes, taking what it read with it; the home device answers with a
`projectSnapshot` — the project as its device last said, and whether its picked
driver enforces the sandbox — and sends another on every change to that while
the project is followed (`RemoteTurnDriver` listens to the app settings and to
the sandbox answer for `servedProjects`, the way it listens to controllers for
`servedChats`). The project's settings are its `projectSettings` document,
which crosses as every document does (`settings.md`): shared with a follower
when the project opens and on every change to them, and kept in this device's
store at that device's origin, outliving the follow. The sandbox answer is an
optional
field rather than a new arm, so it needs no protocol bump: an older build
ignores it and sends none, and a project whose device said nothing keeps its
sandbox controls, as before. A page waits on
`Project.loaded` and draws a spinner until the first one lands, unless
`Project.gone` says the device's listing no longer names the project:
the listing is what answers for a project deleted there, open or not, so a
refused `projectOpen` needs no reply of its own.

**The same page, either device.** `Project.settings` is
`projectSettingsProvider` for this device's and
`RemoteProjectSettingsNotifier` for a paired one's — the same setters, each
written at that device's origin as a `dataWrite` and waited on for its reply;
one refused or unanswered puts the value back and throws `RemoteWriteFailed`,
which the page shows — and `Project.appSettings` is what the rows inherit
from: that device's own app settings, read at its origin.
`ProjectSettingsNotifier.replace` is the home end of a write, re-anchoring the
project's TTLs when that changed. The path, the workspace and the instructions
are left off a paired device's page: they are files there, and nothing here
reads them.

**Its skills and agents come with it, apart.** The project's resolved library,
bodies included, follows the first snapshot as one `projectPrompts`, and is
sent again only when the library changes: a settings write is a few hundred
bytes, not the default project's hundred-odd kilobytes of skills. A peer's
project sends go through one queue (`PairedProjects._inOrder`), so a write's reply goes out
behind the snapshot it set off.
`Project.library` is
`promptLibraryProvider` here and the followed project's library there, so the
composer's `/` and `@` offer the paired device's set and only that; the field
holds the project followed while it is up, so the menu is there when `/` is
typed. What a message names is still resolved where the turn runs, on the home
device, from its own copy. The pages list a paired device's entries and stop:
the view page and Export read the files, and importing or editing one is not
routed.

**Its memories are asked for, not held.** `Project.memories` is a
`MemoryStore` here and `SyncHub.memoriesOf` there, which sends each read or
change as a `memoryCall` and returns the entries of the `reply` that answers
it — the list after a change, the matches for a search. Nothing is kept between calls; the
page keeps what it last drew while the device is away, frozen, and reads again
when it is back.

**Away is frozen, back is read again.** With the device gone the page keeps
what it last had under an offline strip, its rows absorbed; a reconnect's
welcome opens every followed project again rather than trusting what is held.
A project gone from the device's list is dropped.

**Starting a chat there.** `chatStart` asks the home device to make one in the
project with the new-chat screen's settings (`meta`, whole: the home device
keeps the `everyDevice` keys and its own for the rest) and take
the first prompt;
it lists the new
chat before its `reply`, and messages from one peer arrive in
order, so the mirror is there to open by the time the id is. The new-chat
screen shows a spinner until then and the chat page its own until the
snapshot lands. Its badges, settings and voice are left off for a paired
device's project, since they name this device's projects and models; its
starters are that device's library.

`remoteChatsProvider` bridges the hub's `ValueNotifier` into Riverpod, and is
deliberately separate from `chatListProvider`, which reads the local store and
stays sync-unaware. Two sources of truth; the sidebar's `SidebarData` reads both
through its sources (`sidebar_sources.dart`) into its one `SidebarChat` per
chat, a mirror's `running` coming off its `RemoteChatEntry`.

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
