# Sync: paired devices, live mirrors, driving a chat from the other end

Two Entoli devices pair over a QR or typed code, open a WebRTC data channel
between them, and one mirrors the other's chats or drives them remotely.
Commands always run on the chat's home device; a mirror only types, prompts
and approves. The exception is a chat kept offline while that device is away.

## The threat model and how it is answered

| Threat | Answer |
|---|---|
| Passive eavesdropping (Wi-Fi, ISP) | DTLS (mandatory in WebRTC, no opt-out) + app-layer ChaCha20-Poly1305 on every message. Defense in depth: a libwebrtc regression leaks nothing readable. |
| Malicious signaling relay / TURN | Relays shuttle opaque ciphertext. After the handshake everything is AEAD — chat records, titles, even signaling envelopes — under keys the relay never sees. |
| MITM during pairing | The pairing secret travels out-of-band (QR / typed code, 128-bit). The handshake mixes it into HKDF over the full transcript (psk, both ephemeral X25519 keys, both Ed25519 identity keys). Both screens show the resulting SAS; an altered key changes it visibly. |
| Impersonation on reconnect | Each device has a persistent Ed25519 keypair. Peer keys are pinned in `devices.json`; reconnects verify the peer's identity via signed transcript, the handshake refuses an id that is not the hash of the signing key, and `requirePeerId` refuses a different key. |
| Stolen/replayed pairing payload | Pairing secrets are single-use for fresh pairs; reconnect tokens are derived per-pair. Channel keys are per-connection via ephemeral X25519. |
| Message injection/replay/ordering | AEAD nonces are monotonic per-direction counters; a replayed or reordered frame fails its MAC. Role enforcement at dispatch disconnects on violation. |
| The cloud account's provider | iCloud holds public keys, signed, and SDP; the pairing secret is worked out from them on each device and never put there. A provider that swapped a whole card for one of its own would be paired with: comparing the fingerprints is what shows it. |
| Somebody else in the user's Apple Account | Not answered: with iCloud Sync on, a device signed in to the account is the user's. |
| Compromised paired device | Devices are individually revocable. Mirrors are RAM-only on the viewing device, and a chat kept offline is under `sync/`, which no backup carries and unpairing deletes. |

Key hygiene: secrets never enter logs, errors, or `conv.jsonl`. The first wire
message is the handshake itself — no plaintext `hello` before it.

## The handshake

`handshake.dart` runs over a fresh `ByteChannel` before any application
message. Three plaintext messages:

    initiator -> joiner  {"v","role":"i","id","pk","eph","name"}
    joiner -> initiator  {"v","role":"j", ...same..., "sig"}
    initiator -> joiner  {"v","role":"i","sig"}

Both sides sign the transcript (both ephemeral keys, both identity keys, in
fixed role order) with their Ed25519 identity key. Channel keys are
HKDF-SHA256 over the X25519 shared secret and the pairing secret; the pairing
secret never crossed the network. The SAS (eight base32 characters, forty
bits) is derived beside the keys for human confirmation — one 40-bit integer
read out five bits at a time.

**`v` is the protocol version, and a mismatch is refused before anything
else.** `SyncIdentity.protocolVersion` is bumped by any change an older build
could not read. `parse` reads `v` before any other field, so a newer build's
differently-shaped hello still reads as a mismatch; the side that finds it
sends back a bare `{"v","role"}` before giving up, so the other side refuses
too instead of timing out. Both throw `ProtocolMismatchException`, whose
message — "Protocol version mismatch, please update Entoli on both devices" —
is what the pairing page and the device's row show.

That HKDF is asked for `DartHmac` by name. `cryptography_flutter`, a
dependency of `entoli_sync_transport`, declares a `dartPluginClass`, so on
Android it installs itself as `Cryptography.instance` with nothing in the app
calling it, and a plain `Hmac.sha256()` then runs over
a method channel into `javax.crypto`. HKDF's extract step keys its HMAC with
the salt rather than the secret, this handshake passes no salt, and Java's
`SecretKeySpec` throws on a zero-length key — so pairing a phone died at the
last step of a handshake the desktop had already completed. Pure Dart pads an
empty HMAC key like every other short one, so pinning it changes no bytes and
needs no protocol bump.

Nothing catches this in `flutter test`: the plugin reports itself absent on the
Dart VM, so the suite takes the pure-Dart path whichever implementation the
code names. Only a real device reaches the other one. The rule to carry
forward is about HKDF rather than about Android — **a derivation with an empty
salt must name a Dart HMAC**, and a new one that writes `Hmac.sha256()` will
pass every test here and fail on a phone.

The rest of the plugin is left alone deliberately. It only claims ChaCha20 on
Android — its Ed25519 and X25519 are Cupertino-only — and only for payloads
over 2000 bytes, which is resource chunks and not control frames; below that,
and everywhere the plugin is inert, `cryptography` runs ChaCha20 in a
background isolate. Overriding `Cryptography.instance` app-wide would cost
both of those to fix two call sites.

Role order in that transcript is the whole of what makes the two signatures
comparable: signing local-then-remote has each side hashing its own ordering
and every handshake failing to verify. It shipped that way in Phase 1 and was
caught by the first test to run two hubs against each other.

The handshake initiator is always the WebRTC *answer* side (`!weOffered`),
so whichever route brought the two together needs no extra message to decide
who speaks first.

## The peer connection

Every route ends in the same two calls: a `PeerLink`
(`entoli_core/model/sync/peer_link.dart`) negotiates SDP and hands over a
`ByteChannel` (`model/sync/channel.dart`), the whole message, in order and
reliably, that everything here is written over. The hub never names WebRTC:
`SyncHub` takes a `PeerLinkFactory`, `main` binds `RtcLink.create` from
`entoli_sync_transport` (see its `lib/AGENTS.md`), and `testSyncHub` binds
one that throws. The ICE config is built here, in `PeerConnections.iceServers`:
the public STUN servers in `defaultStun`, then the TURN server from settings
with its password read from the secret store per dial, so an edit reaches the
next connection.

## The framing layer

`framing.dart` wraps a `ByteChannel` in ChaCha20-Poly1305 AEAD. Every frame:

    [type: 1 byte][counter: 4 bytes BE][AEAD(cleartext)]

A message past 48KB is several frames, the type's high bit set on all but the
last — see "A conversation does not fit in one frame".

Counters are per-direction and monotonic — a replayed, reordered or spliced
frame fails its MAC.

**Frames leave one at a time.** Sealing is asynchronous and callers do not
wait for each other — a turn publishes what it is doing while the records it
wrote are still going out — so `_dispatch` queues, and `_seal` takes its
counter once rather than reading it on both sides of the await. Without
either, two seals in flight took the same counter and two frames went out
under one nonce: a broken MAC at the far end, and in ChaCha20-Poly1305 the one
thing a nonce must never do. It survived every test that sent one message at a
time, and showed up the first time a real turn ran — which sends several. The header is read with `ByteData.sublistView(frame)`
rather than through `frame.buffer`: a frame off a real data channel is a view
into a larger receive buffer, and going through the buffer ignores where the
view starts. The type byte (control or binary) is associated data, so
a control message can never be mistaken for a resource chunk. `SecureChannel`
exposes `sendJson` / `jsonIncoming` for the NDJSON control protocol and
`sendBinary` for 16KB resource chunks.

## Two rendezvous transports

1. **Same-LAN** (`signaling_server.dart`): HTTP server binding `0.0.0.0` on an
   ephemeral port. QR carries `{hosts, port, one-time code, psk}`. The joiner POSTs its offer;
   the host answers in the same response. The HTTP is cleartext on a direct
   IP and always is: the server only ever sees the SDP blobs (opaque without
   the keys) and a one-time code, the pairing secret travels out-of-band, and
   DTLS + the app-layer AEAD encrypt everything after. Android 9+ blocks
   cleartext by default, which hung pairing at the signaling step — the
   joiner's POST never reached the host — so the manifest carries
   `usesCleartextTraffic` for it.
2. **Internet relay** (`relay_signaler.dart`): both sides dial a user-supplied
   `wss://` URL and join the same room — derived from the pairing secret's
   SHA-256, so the relay learns nothing. A reference relay is
   `tool/sync/sync_relay_server.dart`.

Two devices that are paired have a third, the cloud account they share; see
"Meeting through iCloud".

`startPairingWindow` throws `FirstContact.noRoute` where neither the LAN nor
the relay route is available.

## The pieces

Sync is one object to everything outside it. Under it are the connection's
pieces and then the features, each one thing two devices do:

- **`SyncPeers`** (`peers.dart`) — who is connected, the status the Sync page
  draws, and the liveness ping.
- **`SyncPairing`** (`pairing.dart`) — finding a device, proving who it is,
  keeping a way back. It is the one part of sync with no idea what a chat is:
  it hands back a `LivePeer` through `onReady`, and what that peer then says
  goes to `onMessage`. It puts three pieces together and hands an offer the
  signaling server let in to the one it is for — under a reconnect token to
  `Redial`, under a window's code to `FirstContact`:
  - **`PeerConnections`** (`connections.dart`) — what every route ends in:
    the link, the routes' SDP swaps, the handshake, the hello and filing the
    peer, and the signaling server with its reconnect tokens.
  - **`FirstContact`** (`first_contact.dart`) — the pairing card, the window,
    a code joined. It is the `PairingCard` a
    `FirstPairing` meeting carries, which is how the handshake asks its users
    to compare codes without knowing who shows them.
  - **`Redial`** (`redial.dart`) — a paired device: one attempt at a time,
    its routes in turn, Connect, disconnect and unpairing.
- **`PairedChats`** (`paired_chats.dart`) — the paired devices' chats as this
  device has them: the mirrors, the sidebar's entries, and whether a chat is
  its mirror or the copy kept of it. It sends nothing.
- **`ResourceTransfers`** (`resource_transfers.dart`) — bytes crossing as runs
  of chunks, whatever they are of.
- **`SharedWorkspaces`** (`shared_workspaces.dart`) — a chat's files worked on
  from another device, both ends of it.
- **`SyncHub`** (`sync_hub.dart`) — the composition: it builds the features
  below, routes every message a peer sends to the one it is about, and is the
  one object the app is handed, forwarding to them.

**A feature is a class holding both of its ends.** Serving this device's
chats and mirroring a peer's are two ends of one conversation: every message
one end sends is one the other receives, and a protocol change is never one
without the other. So the split is by what the devices are doing, never by
which end you are looking from, and each file reads top to bottom as the
mirror's half, then the home device's. Inside, `_serve…` is the home device
answering a message and `_on…` the mirror taking one.

- **`ChatMirroring`** (`chat_mirroring.dart`) — a chat followed: the open
  from where the mirror got to, the snapshot and the paged log, and every
  change written at home sent on.
- **`ChatWrites`** (`chat_writes.dart`) — a mirrored chat written to: it is
  the repository's `RemoteChats`, and the home device's checks on each write.
- **`DrivenTurns`** (`driven_turns.dart`) — a turn driven from a mirror: the
  prompt, a chat started there, the verbs, and the turn's state coming back.
- **`SubAgentTranscripts`** (`sub_agent_transcripts.dart`), **`PairedProjects`**
  (`paired_projects.dart`), **`ProjectMemories`** (`project_memories.dart`),
  **`ChatResources`** (`chat_resources.dart`: attachments, artifacts, the plan
  and a kept chat's files), `SharedWorkspaces`, `OfflineChats` and
  `SettingsSync`, each the same way.

What they share is `SyncHost` (`sync_host.dart`): the peers, this device's
repository and turns once attached, `PeerRequests` (`peer_requests.dart`,
below), and `ChatListing`, what the peers were last told this device has.
Following anything across reconnects is `Follows` (`follows.dart`): a chat, a
sub-agent's transcript and a project are each a set of keys asked for again
whenever the peer holding them is back, and the feature says how to ask.

**A feature takes its own messages.** Each is a `SyncFeature`, whose
`handle` switches over the arms it is given and decides which of them hold up
what that peer sent next: one it leaves running is a deliberate exception,
said beside it. `SyncHub._featureFor` is the table of which arm goes to
which feature, and is exhaustive, so a new arm still stops the build until it
is given to one. The connection's own arms — ping, a reply, a chunk, the
listing that three features read — `_dispatch` answers itself.

`PeerConnections` owns the three decisions above the wire:

- **Who speaks first.** Handshake initiator = `!weOffered`, per route.
- **Who may dial again.** A pairing window arms its one-time code; every
  completed pair also arms a reconnect token derived from the pair's secret,
  so paired devices redial without re-pairing while the app's server is up.
- **What the relay learns.** Nothing readable. Rooms are derived from pairing
  secrets; SDP blobs are opaque; channel keys come from material that never
  crossed any network.

`SyncHub` lives in `AppSession`, torn down in `dispose` beside the sweep and
the backend. It is built in `main` after the config and store, reads settings
through a closure deferred to the container, and is injected via
`syncHubProvider` (throw-unimplemented, overridden in main, faked in tests).

Neither rendezvous is named by the hub. The LAN server arrives as a factory
that answers null where a platform cannot listen, and the relay as a
`RelayDial` returning the `RelaySignaling` the room is read through —
`RelaySignaler.connect` in a running app. The interface is what lets a test
open a pairing window without a socket under it; the concrete class is still
what `roomFor` lives on, which is a hash rather than a connection.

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
told even if it never opened the records.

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
`continued` bit (0x80) in the type byte of all but the last, and the far end
joins them before handing the message up. The type byte is the AEAD's
associated data, so the bit cannot be flipped, and the counter keeps the
pieces in order; one message's pieces are one link of the send chain, so
nothing lands between them. Above the framing only a snapshot's records are
paged, 64 to a `recordAppend`, so that the mirror can say how far it has got:
`MirrorChat` counts what it holds against `totalLines`, `PairedChats.loads`
publishes the percentage, and the strip says "Downloading" while the page
shows a spinner rather than an empty chat. The conversation itself is not
redrawn until the last page is here: each page would replay a log longer
than the last. The snapshot and every piece are
queued in one go, so no append a turn makes meanwhile lands between them. A
project's library is one `projectPrompts`, and a prompt's attachments ride
inside it.

### Attachments

An attachment's bytes are requested by `resourceRequest{id}` and answered by a
run of `resourceChunk{id, bytesB64, done}` — base64 inside ordinary control
frames, 32KB of source bytes each — not for the frame limit, which the
framing takes care of, but so a file is never one base64 string at either end.
Correlation stays trivial and every frame
rides the same AEAD as the rest of the traffic; binary framing can come later
with no protocol change, since the type byte already separates the streams. A
resource that is not there answers with an empty final chunk, so the asking
side gets a null rather than a hang.

**The other way, an attachment rides inside its prompt.** A mirror's `send`
puts each attachment's bytes in `promptSend`'s (or `chatStart`'s) `files`,
base64; the home device hands them to its own `ChatController.send`, which
saves them under the chat as a local attachment would be. It used to send them
ahead as unrequested chunks, which needed a per-peer holding area, a way to
say some never came, and a cleanup for those never claimed — all for a case an
ordered, reliable channel does not have.

`SyncByteCache` holds what came back, bounded at 64MB of bytes rather than a
count of entries — an image-heavy conversation is where the megabytes are. It
belongs to `PairedChats` rather than to the page that shows them, so a mirror
being dropped takes its bytes with it.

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
artifact again, and that record's arrival drops the cache entry, so the next
open refetches.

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

`MirrorChatController` is deliberately its own provider family rather than an
arm of `chatControllerProvider`: that one's build hits the local disk and wires
appends into the repository, both of which are exactly wrong for a chat whose
home device is elsewhere. Records replay through the same pure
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
  `packages/entoli_core/lib/model/AGENTS.md`.
- **The files** are `ChatFiles`: the chat's own, and its workspace less
  version control's directories. One changed on both sides is kept both ways,
  the copy's as `name (conflict <hash>)`. An execute bit does not cross.
- **The settings**, the chat's and its project's, are each the later change's
  (`SettingsDocument.takeNewer`), by the two devices' own clocks; with neither
  changed, the home's stand. What commands may touch, and their environment,
  stays each device's own, and a project's crosses without it. The project's
  settings page writes the copy's while that device is away.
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

**A write waits for its echo.** `ChatWrites` sends it and returns when the
`stateDiff`, `metaPatch` or `chatDeleted` it causes comes back, so a caller
awaiting a save draws what the home device wrote rather than what was asked
for — and the save button's spinner is the loading state. The home device
answers a writer that does not follow the chat directly (`_answerWriter`),
since those messages go to subscribers only. A home device gone ends the wait
with nothing written, and a page reading a mirror whose device is away offers
no writes at all.

**Nothing to hold for these.** A paired device is the user's own. What the home
end does check is that the id is one of its chats (`_ours`) — a write naming any
other would create one — and it keeps the chat's id and project from its own
copy, since a move is not a state write. Moving is not routed: where to is a
project on the home device, which this device cannot list yet.

**Editing the conversation is a turn verb.** Edit, regenerate and the thread
arrows go through `TurnDriver` to the home device's `ChatController`, taken
from a following device like a prompt, and the editing row shows while the
device is online. A thread change is computed from the conversation the controller
holds, which is the home device's.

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
a large message as a whole one, so the handshake refuses it up front with a
version mismatch instead. Both devices update together. **Adding, removing or
renaming a `SyncMessage` arm bumps `protocolVersion`.**

**A paired device's projects are in the project switcher**, named
`Device · project` — and a device's default project is the device's name
alone, since the local default has no name either and this would be the one
place in the app that invented one. Picking one lists that device's chats in
that project, with no date grouping: a mirror answers to no date this sidebar
could place it under.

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
`projectSnapshot` — the project's `ProjectSettings` and the `AppSettings` they
inherit from, whole, and whether its picked driver enforces the sandbox — and
sends another on every change to any of them while it is followed
(`RemoteTurnDriver` listens to the providers for `servedProjects`, the way it
listens to controllers for `servedChats`). The sandbox answer is an optional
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
sent as a `projectWrite` and waited on for its reply, the value put back where
it was refused — and
`Project.appSettings` is the inherited values the rows name, that device's.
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
project with the new-chat screen's settings (`meta`, its shared part) and take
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
stays sync-unaware. Two sources of truth, never merged.

### A sub-agent's transcript

A `task` drawer open on a mirror follows the sub-agent's transcript on the
home device (see "Following one while it runs" in
`packages/entoli_core/lib/agent/AGENTS.md`). `subAgentOpen{fromLine}` asks for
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

`promptSend`, `chatStart`, `memoryCall`, `projectWrite`, `projectCreate`,
`projectDelete` and `mcpSetup` carry a `requestId` and are answered by one
`reply`: `ok`, the chat a start made, the entries a memory call read, and
whether a server set up from a mirror's card then wants a sign-in.
`mcpSetup`, protocol 14, carries what that card took, secrets or a sign-in,
to the chat's device, from a peer following the chat only, and only for a
server that chat's project has (see "The agent adding one" in
`packages/entoli_core/lib/agent/mcp/AGENTS.md`). The asker waits through the same echo list the chat writes use
(`PeerRequests.reply` over `send`), so a device away or silent is a null after 30s and a
refusal is an answer at once rather than that wait. A home device's create
and delete list the projects again before replying, so the asker can select
what it made. A prompt that did not land says so in a snack bar
(`Undelivered`).

## Driving a turn from the other end

**Nothing about a turn ever moves.** A prompt typed on a mirror is *run* on the
chat's home device, by the same `ChatController` a locally typed one goes
through — same model, same workspace, same log, and the reply comes back as the
ordinary record stream that was already mirroring. What crosses the wire is the
asking and the answering. The commands stay where the files are, which is the
whole reason the chat has a home device at all.

**There is no lock.** A paired device is the user's own, so any device
following a chat may drive it: every arm that drives a turn — `promptSend`,
`turnResume`, `turnAbort`, `approvalRespond`, `questionsRespond`, the
edit verbs and `cardState`, a dynamic card's move — is taken at the home device from a peer that has the chat open
(`_follows`, its subscription) and dropped from one that does not, since an id
it was never shown names nothing to drive. There was a control lock, one
holder at a time with Take control and Hand back; it guarded nothing a paired
device is not already trusted with, and only made a mirror press a button
before typing.

**The turn-scoped state is its own message.** Whether a turn is running, what
it is waiting to be allowed, what it is waiting to be told, the line the
spinner is on: none of that is in `conv.jsonl`, so `turnState` carries the lot
on every change. Whole rather than a diff — it is small, and a diff would be a
second account of what is pending. An `ask_user` travels as `SyncAsk{id,
argumentsJson}` and the mirror rebuilds the questions with the same
`askQuestionsFrom` the home device used, so the panel is the model's own words
rather than a second encoding of them. `AskRequest.argumentsJson` exists for
that and nothing else reads it.

The chat's sub-agents at work ride on `turnState` too (`subAgents`, a list of
`RunningSubAgent`), since a background one outlives the turn and is no more in
`conv.jsonl` than the spinner is; a mirror draws them in its strip as the home
device does. Stopping one there is `subAgentStop{chatId, agentId}`, taken like
`turnAbort`. Both made the protocol 13.

`RemoteTurnDriver` is the home end, read once in `main` for its effect the way
`TurnKeepAlive` is. It holds one `ChatController` open per **watched** chat,
because a mirror has to see a turn happening; that is what
`SyncHub.servedChats` is for. Publishing is the
same subscription's other half, and it is deduplicated: `ChatViewState` has no
`==` and is replaced on every flush of a streaming reply, tens of times a
second, while none of what `turnState` carries changes between them. The words
themselves cross as records.

`TurnDriver` is the interface the two controllers meet on, so `TurnSurface`,
`TurnQuestions`, `Composer` and the approval banner are the same widgets at
both ends. `ChatController` implements it by running the turn;
`MirrorChatController` implements it by sending, attachments inside the
prompt (see "Attachments"). `chatViewProvider` is the view from whichever controller a chat has, for
a page — the Context page — that only reads it.

Offline outranks everything a mirror last heard. A status line from before the
connection dropped is a turn claiming to still be alive, and an approval
nothing can carry the answer to is worse than no approval — so `_viewOf` blanks
them all.

### The pairing secret is not a valid base64 length

`generatePsk` is 32 random bytes as base64url with the padding stripped, so a
secret fits a QR without an `=` in it — 43 characters, which is not a multiple
of four. `base64Decode` refuses that outright, so the handshake normalises
first. Every literal anyone reached for in a test happened to be a length the
strict decoder accepted, which is why no test found it and the first real
pairing did.

### Two things a loopback channel will not tell you

Both of these shipped, and both passed every test over a loopback
`ByteChannel`. They are here because the next change to this layer can make
either mistake again and nothing automated will notice.

**A frame off a real data channel is a view into a larger buffer.** The header
is read with `ByteData.sublistView(frame)`; `ByteData.view(frame.buffer)`
ignores where the view starts, so the counter came out of whatever happened to
be in front of it. A loopback channel hands back freshly allocated lists at
offset zero, where the two spellings agree.

**Nothing the peer sends may be dropped before this side listens.** The other
side sends the moment *its* human has confirmed the codes, which can be long
before ours has. `SecureChannel.incoming` is single-subscription so it buffers
until the pump attaches, and the hello is read off that one subscription
rather than a second `firstWhere`. A broadcast stream here dropped whatever
landed in the gap — a microtask on loopback, a whole event-loop turn on
WebRTC. What arrives before this side has agreed is held rather than handled:
a welcome applied before the codes matched would leave mirrors behind from a
pairing that was then refused.

`SyncHub.establishForTest` is the seam: it runs the shared tail of every route
— handshake, codes-matched gate, hello, filing the peer — over a `ByteChannel`
a test supplies, so `sync_hub_pair_test.dart` stands two real hubs on a
loopback pair and proves welcome, snapshot, appends, resources, offline and
resume-from-line with no transport, offer or signaling underneath. It opens a
pairing card first, because every real route does and the codes-matched gate
has nowhere to ask otherwise.

Widget tests do not go through a hub at all: `TestApp.create(remotes:,
mirrors:, control:, drivenBy:)` overrides the four providers the pages read,
which is also what keeps every sync-unaware test working, since there is no
`SyncHub` in the container to throw. `sendForTest` is the other seam on the
hub: it sends past the mirror-side guard, which is the only way to check that
the *home* device is what refuses a peer holding nothing.

## Keeping a connection through the screen going dark

On Android the process freezes when the screen does, and a frozen process's
data channel is a channel the peer has already lost — this is why the phone's
end of a pair goes quiet overnight while the desktop still lists it. The
answer is the foreground service of "Staying alive off screen" in
`android/AGENTS.md`, as the sync `BackgroundJob`.

`SyncKeepAlive` (`sync_keep_alive.dart`) is the keep-alive's owner, the same
shape `TurnKeepAlive` is for turns: it watches `hub.peers`, reports the
connected peers to `BackgroundWork.syncing`, and answers the notification's
Disconnect by calling the same `hub.disconnect` the Sync page's row does —
which is what drops the statuses, empties the list, and releases the service.
What "connected" means is `PeerStatus.isEngaged`'s, beside the statuses it
names: a dial counts, and a status added later is decided once beside the
enum rather than again in the keep-alive. The hold is the setting's:
`syncKeepAlive` in `settings.json`, off by default (a wake lock and a
notification for as long as a device is connected is a cost nobody opted
into), read live through a closure the way the hub reads its own settings,
and reached by the switch itself through a `ref.listen` on the provider —
so turning it off mid-connection releases at once, not at the next status
change. A peers change that answers what the last one answered does not
cross the channel at all: a failing dial elsewhere and a registry seed are
free.

What it does not buy: a peer dialling *in* while nothing holds the process.
Android refuses to start a foreground service from the background, so an
inbound dial against a frozen process still fails honestly — the setting
covers keeping a connection, not answering one with the app dead. And Android
15's six-hour-a-day `dataSync` cap ends the hold the way it ends a turn's:
`onTimeout` drops the service and leaves the connection merely killable.

## The container's half of the hub

The hub is built in `main` before the container, so the repository the whole
serving side is built on — the chat list in a welcome, the change feed behind
every append, the records a `chatOpen` is answered with — has to be handed to
it afterwards. `attach` is called in `main`, **before `ensureReady`**: that is
what starts listening, and a peer landing during it would otherwise run the
whole handshake against a hub with no repository and be sent no welcome.

It shipped called from nowhere. Every test called it in its own harness, so a
real device paired, went green, and served nothing at all. `main` is not
reachable from a test, so what is pinned instead is the symptom —
`SyncHub.isServing`, false for a hub that will serve nothing.

The Sync page's device list is `peers` and not the registry, for the same
kind of reason: the registry read the page was holding was made when the page
was built, so a device paired while it was open did not appear until the page
was left and come back to. `ensureReady` seeds `peers` from the registry
before anything else, so the already-paired are there from the first frame.

## What a device is called

The sync device name is the machine's own hostname where it has one, falling
back to the first characters of the key fingerprint. A user's own name for it
wins over both. The hostname comes in as a constructor argument rather than
being read in the hub, because `Platform.localHostname` is not the answer
everywhere: on the phones it is `localhost`, so the system device name is read
through `agent_chat/device` instead (`SystemDeviceName`). Android answers
`Settings.Global device_name`, the name the user set in system settings,
falling back to `Build.MODEL`; `minSdk` is 26 and the setting has been there
since 24, so no fallback path is needed. iOS answers `UIDevice.current.name`,
which from iOS 16 is the model ("iPhone") unless the app holds Apple's
user-assigned-device-name entitlement, which it does not. The read is async
because it crosses a method channel, which is why `deviceHostname` is a
`Future<String?>` and `main` awaits it.

A name is for showing and nothing else: no token, probe, discovery reply or
key involves one. A peer's record takes the name the peer gives on every
connection until the user renames it here (`PairedDevice.renamed`), after
which the user's stands; a record from before the flag is the user's,
"localhost" aside (8.9.0's migration).

## Being dialled again

Two things have to be true for a paired device to reconnect, and neither was.

**Somebody has to answer.** `ensureReady` arms a reconnect token per paired
device, which lets the offer past the signaling server — but the subscription
that answers offers was started only by `startPairingWindow`. With no window
open there was nothing listening, so the offer was accepted and never replied
to, and the dialling side waited out its timeout. The subscription now lives
as long as the server does. An offer carries the token it came in under, which
is the only thing in the request that says which pair it is: that decides the
secret its handshake runs against, and that it is a reconnect at all rather
than a stranger to show a code to.

**The address has to still be there tomorrow.** The signaling server binds
`preferredSignalingPort` and falls back to an ephemeral one only where that is
taken — which on a desktop means a second Entoli is already running, and that
one is then the reachable one, which is the right way round since this one can
still dial out. Binding ephemeral always was why a stored address was refused
the moment either side restarted, and so why a LAN reconnect never worked
twice. A dial therefore tries the port a device was last seen on and then the
one it would normally be on — the fixed port being a bootstrap for the first
reconnect after a restart, not the mechanism. What a peer announces in its
`hello` is the durable answer. Nothing is exposed by a predictable port: the
routes refuse everything without a code or a token.

Revoking has to reach the token as well as the registry. It did not, and a
revoked device went on being admitted and answered until something restarted —
everything else about it was cleared.

**Somebody has to go on answering.** `cancelPairingWindow` disarms the code
but leaves the offers subscription up, because every pairing ends by closing
its window — cancelling it there made the first successful pair also the last
time anything answered a dial.

**Both sides have to know where the other is.** Only the device that dialled
learns an address, so the other one had no route and said so. The `hello` now
carries every address the sender can be dialled back on (`addrs`), and
`markSeen` records them, the one that answered first — a device that is not listening sends
nothing, which is the honest answer. A completed pairing also starts this
device listening, which before it had no reason to be doing.

**A dead address costs seconds, not the dial.** A device has addresses on
networks the other is not on — a LAN seen from a tailnet, a docker bridge —
and those drop rather than refuse. Tried in turn under the offer's 45s, two of
them outlasted the host's 30s patience before the one that worked was reached,
which is what "sync does not work over Tailscale" was. `LanSignaler` probes
every address's health route at once for 3s and posts the offer to those that
answered, one at a time in the order they did: one at a time because a host
reachable on two addresses would otherwise answer one reconnect twice.

**Where every saved address has gone stale, the LAN is asked.** A tailnet
address does not move; a LAN one does, between connections. So `connect` tries
the saved addresses and then `discover`: one UDP datagram to the limited
broadcast and to each private /24's, on the usual port, carrying the probe
below, and two seconds for replies. The server listens on UDP beside its HTTP,
and replies, with its port, only to a probe for a token it holds. The
broadcast goes out from that same socket rather than an ephemeral one: a
stateful firewall cannot match a reply from a host to a packet sent to a
broadcast address, so the reply has to arrive at a port the rule already
opens. One rule, TCP and UDP 47921, is then both being dialled and dialling,
and a LAN dial that reaches nobody says so in its error. Windows and macOS
firewall by app rather than by port, and Fedora Workstation opens 1025-65535;
the hand-written Linux rule that opens only TCP is the case this is for. Replies from
this device's own addresses are dropped, since its own server holds the same
token and would take the offer.

It was a scan of the /24s first, and is not because 253 connects to one port
is the horizontal scan a campus or office network quarantines a device for;
a broadcast is what every printer sends. What it costs: Android may drop
broadcasts with the screen off, so a phone in a pocket may not answer, and
iOS sends none at all without Apple's multicast entitlement, which this app
does not have — the send fails, is logged, and the dial goes on to the relay.

**Nobody has to press Connect.** `AutoConnect` (`auto_connect.dart`, the
advanced Connect automatically switch, on by default) dials every paired
device that is out of reach: at launch, on coming back to the app, and after
a drop at intervals from 2s doubling to 5 minutes. It reads nothing but the peers'
statuses. Its dials leave the status alone until one connects, so an
unreachable device neither flickers on the page nor holds the keep-alive.

**One attempt per device** (`Attempts`, `attempts.dart`), a dial or an
answer. A press of Connect joins the one under way, or replaces an automatic
dial, which may not wake the device as it may. Two devices dialling each other
would each close the connection the other kept, so the larger id's dial
stands once it has reached the other device: that one drops its own to answer,
and the larger answers back only if its dial then fails. A stopped attempt
closes what it opened, and one that got through anyway is refused by the
`check` before the peer is adopted. What a connection is for, a first pairing
or a reconnect, is a `Meeting`, which every route is handed.

**A dial that reaches nobody opens no peer connection.** Dials now repeat for
as long as a device is away, so every route goes through `PeerConnections.open`, which
creates the link only once the route asks for it: on the LAN, when an address
has answered its probe.

**A disconnect stays one.** `PeerStatus.disconnected` is offline by the user's
choice, which `AutoConnect` leaves alone until a Connect or a restart. The
`disconnect` message says so to the other device, which would otherwise dial
straight back. It is the last message before the link closes, and the reader
closes first: closing the sender's end at once loses it.

**The token goes only to a host that proves it holds it.** Whoever is on the
network hears a broadcast, café Wi-Fi or a carrier's 10/8, and a stale saved
address may now be someone else's, while the token admits offers at the peer
and is its relay room's name. So a reconnect's probe, over HTTP as
`POST /entoli/probe` or in the broadcast, is a fresh nonce and an HMAC of it
under the token (`SignalingRoutes.probeFor`); the host answers, with its own
HMAC under a different label, only for a token it holds, and the dialler
checks that before the offer is sent. An impostor learns an HMAC over a random
nonce, and a host that answers nobody else is no use for reflecting traffic. This stops impostors, not an
observer on the path, who reads the cleartext offer either way. A host that
answers the probe 404 is a build from before it, and with nothing else
reached the dial says so as a version mismatch. Pairing by code still probes
`/entoli/health`: there is no token yet, and the code came by the QR.

## Meeting through iCloud

`CloudSync` (`cloud/cloud_sync.dart`, with `CloudDialer` swapping the SDP) is
the user's own devices pairing with no code and dialling each other from
anywhere, over notes in their iCloud account: the core's `CloudBoard`, which `entoli_cloud` is on an Apple build
signed for it and nothing is elsewhere. Off with Enable iCloud Sync, an
advanced setting, on by default and drawn only where there is a board.

**A device leaves a card** (`DeviceCard`): its identity's public key, an
X25519 public key derived from the same seed and signed by it, its name and
the day. Reading another's card pairs with it, with the secret both work out
by X25519, so there are no codes to compare: being in the account is the
proof. A pair that has a secret keeps it. A card a month old is a device that
is gone, so nothing pairs with it, and a running device renews its own daily.

**A device paired this way cannot be unpaired or renamed while iCloud Sync is
on** (`SyncHub.cloudKeeps`): the Sync page draws neither for it. The record's
`viaCloud` says which those are, so a pair made by hand is the user's own.

**Unpairing holds.** The registry keeps the ids the user unpaired, and their
cards are passed over until that device is paired with by hand.

**A dial over the board** is an offer left for a device, which answers with a
note of its own. The other device hears by push, the dialler by push or by
looking every 5s for 45, and the dialler clears both away. The handshake still
runs on the pair's secret, so a note nobody in the pair wrote goes nowhere.

**Only a press of Connect wakes a phone.** Its card says it sleeps, and
automatic dials leave one that does alone, or a Mac would wake a phone in a
pocket every five minutes. CloudKit's push is for the whole database, so a
dial between two Macs wakes the phones too: one left unanswered is not
repeated unasked for an hour, unless that device dials meanwhile or the user
comes back to the app. iOS gives a woken app about half a minute, and a Live
Activity cannot be started from there, so Keep connected off screen has
nothing to hold a connection made that way with.

## When something on the wire goes wrong

`logFailure("sync", …)` on the paths that catch and drop — see "Saying what it
did" in the root `AGENTS.md` for the rule. Nothing logged here may carry a
pairing secret, an SDP blob, or anything out of a conversation.

**A device that dies is gone in seconds.** A peer killed or cut off sends no
close, so its data channel never ends by itself and ICE goes on probing every
candidate path — a wall of STUN lines in the native log. The heartbeat in
`watchLiveness` is the one check: a ping every 5s, and 15s unanswered closes
the peer, which stops the probing and takes it offline through `_peerGone`.
Any frame counts as the answer — `SecureChannel.lastFrame`, stamped as each
frame is read, a piece of a message included. Counting whole messages was not
enough: a pong waits behind whatever the other side is sending, and a
snapshot of a long conversation over a slow relay takes more than 15s to
arrive whole, so the link dropped, reconnected, asked for the same snapshot
and dropped again.
It was 30s and 75s, which left a dead peer listed and probed for up to a
minute and three quarters. Watching ICE's connection state would see a dead
transport sooner, but not an app stuck while WebRTC's threads still answer,
and the heartbeat sees both.
## What the Sync page can do about a peer

Connect, disconnect, revoke, and one line saying why the last dial failed.
Connect All, above the list, connects every device that is not.
`connect` words that reason once and uses it twice — the row keeps it and the
thrown exception puts the device's name on the front — because the row holding
a null while the snack bar held a sentence was the honest half going missing.
A `Future` handed to `onPressed` is dropped and its failure is unhandled, so
every one of those buttons goes through a catch that reports.

Revoking asks first, and says what it does not do: the other device keeps this
one until somebody revokes there too.

**The row is the device's page's way in.** Clicking a paired device's row
pushes `PairedDevicePage` — the record as this device holds it (the name, the
connection, when it was last reached and on which address, when it was
paired), a rename beside the name, and under all of it the two fingerprints a
pair exists to compare: the peer's, read off the record itself
(`PairedDevice.fingerprint`, which asks `SyncIdentity.fingerprintOf` — both
codes come from one function), and this device's own
labelled "This device". That is where the fingerprint belongs in the
interface and is the only place it is drawn — the Sync page itself carries
none. The point of a fingerprint is two displays agreeing, and this is a page
where one finally has a pair: "Device fingerprint" here against "This
device" *on the other device*. The paragraph under both codes says what they
are (public, naming a key, granting nothing — connecting still needs the
pairing code) and asks the comparison, which no bare hex row on a list could.
`rename` is the registry's verb, one-sided like every name in it: it replaces
the record (`PairedDevice.withName` on both registry implementations — the
name is final on it) and `SyncPeers.renamed` moves the name through the
status without touching whatever the connection earned. A peer's name is
said from one book on every surface, and the surfaces *read* it rather than
hold it: the row sees the `PeerState` the write updated, the chat page's
driven line derives from that same state (`SyncHub.rename` re-runs
`_refreshDriven` — no control change to hang a follow-on on), and the
mirrors' Remotes rows derive theirs at every `PairedChats.relist`.
`MirrorChat.deviceName` and `LivePeer.deviceName` both survive as
establish-time fallbacks for a device gone missing from the book, which is
why neither had to grow a second writer. Before this rename work, the row
showed the new name while the driven line and the Remotes rows kept the old
one until a reconnect.
Connect and disconnect live on the row and on the page — the row keeps them
on sight of the list, the page beside the status they act on (one being
connected to has Cancel), and every one goes through one `catchAndSay` beside `say`: a
sync verb's future nobody awaits, caught and reported, the mounted check on
the report. Revoke
is on both, asking first through one shared dialog (`confirmRevokeDevice`),
which owns the revoke's failure the same way; confirming from the page pops
it, leaving nothing for it to stand in for.

## The pairing flows as pages

Any pairing started — a window, or a pasted or scanned code — goes to a
screen of its own, and the Sync page's controls never move for any of it:
pairing another device stays one button away on the page the whole time.
There used to be an inline status that *replaced* the controls with
"Paired." while any pairing was in flight; that made the first pairing the
last until something reset it, which is why nothing here renders the
`PairingActivity` on the list page.

- **Window host** (`PairingWindowPage`): the QR, the codes confirm, then the
  paired screen. "Pair another device" opens a fresh window *on the same
  page* — a `bool` over the page holds a spinner across the gap where
  `startPairingWindow` cancels the old activity before opening the new, so
  the page never says "Pairing cancelled." for a window it is opening.
- **Joiner** (`PairingJoinPage`): pushed by Pair (scanned or pasted), which
  does not await `pairWith` — the page starts it one post-frame in, so the
  wait it is pushed for is what is on screen. A throw with the activity still
  null (usually a code that decodes to nothing) is said and the page pops;
  otherwise the failed arm is on the page.

The two build on `_PairingStageView` — confirm, paired, failed; the
connecting arm is the hosting page's own (the window's QR; a spinner
elsewhere). `PairingJoinPage` builds its whole body with
`watching(context, flow, waitLabel)`: spinner before the activity, then the
stages, pair-another and Done wired. Back is one `_cancelOnBack` scope — the pop
contract (cancel before dispose, tree unlocked) stated once, the per-screen
verb its argument: `cancelPairing` on the joiner, `cancelPairingWindow` on the
window. "Pair another device" is both variants: the window's reopens in place;
the joiner pushes a fresh `PairingWindowPage` over itself
(`PairingWindowPage.openAnother`, the same verb the Sync page's button is).

**Every route opens the pairing card before its handshake.** A route that
ran its handshake with `activity == null` found `_note` a no-op: the
codes-matched gate paused, rendered nothing anywhere, and the pairing hung on
both ends at the same step. A test cannot catch a hang-that-renders-nothing,
and none of them did. The rule is enforced rather than assumed: the gate
(pinned by `pairingGateForTest`) refuses a *fresh* pair where the activity has
gone — the arm whose human backed out while the dial was still connecting
arrives with no screen to show codes on, and fails the handshake instead of
arming a confirmation nobody can complete, which is what had the channel and
its LivePeer leaking until some future pairing action completed the
complement.

Going back cancels through a `PopScope` rather than `dispose`: `dispose` runs
with the widget tree locked, and the activity notifier's
`ValueListenableBuilder` would otherwise be told to rebuild mid-unmount. The
paste-a-code field has a camera-scan button on the phones, Android and iOS
(`_canScan`), which opens `ScanQrPage` over the `CodeScanner` that
`entoli_scanner` binds (see `packages/entoli_scanner/lib/AGENTS.md`): the
Android manifest carries `CAMERA` and a non-required camera feature for it,
and iOS's `Info.plist` the `NSCameraUsageDescription` the permission prompt
shows.

## Keeping the profile and providers in step

A pair keeps the user's profile and their providers the same on both devices,
each provider's key with it. It is opt in per pair, and the choice is who wins
a conflict: this device, the peer, or neither, which is the two not syncing
these at all. The first time two devices meet with nothing chosen, both ask
(`SettingsSyncPrompt` over the shell, the same three segments as the paired
device's page, `SettingsSyncChoice`); a choice made on either is sent with the
time it was made, and the later of the two devices' choices is both's
(`SyncPrecedence.later`, ties broken by winner so both settle the same way).
Nothing but the question travels until one has been made.

The pieces are three, each a class. `mergeSettings`
(`packages/entoli_core/lib/model/sync/settings_merge.dart`) is the pure merge:
items are `profile` and `provider:<id>`, each a map of fields and each of a
`SyncedKind`, which says what else must hold of its own. The merge is three-way
against what the two last agreed. A field only one side changed since keeps that
edit, so the latest edit wins wherever there is no conflict; one both changed
differently is the winner's; an item one side removed and the other left alone
goes, and one removed against an edit is the winner's to keep or drop. With
nothing agreed, a first sync, an item one side has is kept and one both have and
that differs is taken whole from the winner: the profile the user chose to keep,
not a mix. A provider's hand-added models are the exception: `SyncedProviders`
splits them into a field each (`customModels:<id>`) for the merge and its base,
and one only one device has is kept even at a first sync. The app's remote
MCP servers are a kind too (`mcp:<id>`, with their headers), and the one kind
a device can leave out: each that syncs them holds an `mcp` item, and where
either lacks it the kind's items stay out of the merge on both sides
(`SyncedKind.sharedBy`), so switching it off on one device is not read as
removing every server from the other. The merge is symmetric, which the tests hold: either side
reaches the same items. `SettingsSync`
(`packages/entoli_app/lib/data/sync/settings_sync.dart`, owned by the hub) is
the exchange: on connecting and on every change each side sends a
`settingsOffer` of what it has, the other merges it with its own and answers
with a `reply` holding the result, and both store that as agreed. A reply is
merged against what this device last sent rather than the agreed base, so an
edit made while the offer was out is still this device's and goes out again.
Every offer is answered, if only with the precedence, so one is never left
waiting; one is out per pair at a time, since a second would move what the
first's reply is merged against, and edits made meanwhile go with the offer the
reply prompts. A new choice of precedence is which settings to keep, as at a
first sync, so what the pair agreed under the old one is dropped.
`SettingsSyncDriver` (`packages/entoli_app/lib/app/settings_sync.dart`) is the
app's side of the `SyncedSettings` port, over one `_Kept` for each kind: it
reads the settings and the secret store into items and writes merged items back
through `saveProfileSettings`, `setProviderKey` and `setProviders`, and tells the
exchange of every change to either. A CLI provider's `command` and `env` are
this machine's, so they are not synced and a merged provider keeps the local
ones: `LlmProviderConfig.toPortableJson` and `fromPortable` say which fields
those are.

What a project or a chat sets for itself says whether it means the same on
another device (`Setting.reach`), and a test holds each to saying.

A provider is synced by its id, so a rename on one device is the same
provider renamed on the other, the winner's name where both renamed it. Names
stay unique (`providerNameKey`: case and surrounding space aside), being what
the user tells two apart by: two entries the merge leaves sharing one — each
device having added Ollama Cloud for itself, under an id of its own — are one
too many. The one the winner has under that name stays, and the other goes
with its key and a program's sign-in; where the winner has neither under it,
the first by id. A chat or a model role names its provider by id, so on the
device whose entry went the driver hands `setProviders` what replaced it:
the roles move to the kept one, and the chats follow `providerAliases`, this
machine's map of a replaced id to its replacement, which `chatModelOf` reads
through. The exchange reaches peers by id, through the hub's
send, and the hub tells it which are connected.

What a pair agreed is kept per peer in `sync/settings/<peer-id>.json`
(`FileSettingsLedger`), with the precedence; `SettingsSync` is its only
writer, so it reads each once and keeps it, and the offer awaiting a reply
lives in memory, meaning nothing past the connection. It holds a
hash of each field, not the field, so the keys are not on disk outside the
secret store; a hash is enough to tell which side changed a field. Unpairing
deletes it, and the next pair asks again: a choice the peer still holds from
before the pairing (`PairedDevice.addedAt`) is not adopted, the peer having
forgotten nothing if only this side unpaired.

## Secrets at rest

`SecretStore` is the interface; the port picks the implementation:

- **Linux**: `KeyringSecretStore` over the FreeDesktop Secret Service API
  (`freedesktop_secret`), items labelled "Entoli — sync identity" and
  "Entoli — paired devices" (and one per other kind, named by its key). The
  labels follow the app's name, so a debug build reads "Entoli (Debug)" —
  and its lookups carry a `build` attribute, so the two installs' items are
  separate, the keyring-side twin of the `entoli-debug` data directory.
  Falls back to `FileSecretStore` where no service answers (headless, minimal
  WM, the dev toolbox).
- **Android**: `FileSecretStore` under app-private storage — already out of
  every other app's reach — until Keystore wiring lands.

`encrypted` says which a build got. The provider settings read it: the
provider page's Advanced key field words its helper text by it, since "OS
keyring" and "app secret store" are different promises to make.

Sync is not the only tenant. `AppSecrets`
(`packages/entoli_core/lib/model/app_secrets.dart`) holds the provider API keys
(`provider-keys`, one JSON map under one item — one item per provider would make
a user browsing their keyring count providers) and the TURN password
(`turn-password`) in the same store. Its reads are served from a mirror filled
once at startup, because `LlmRegistry` resolves a key on the path to every model
call; the writers are the settings notifiers, which store or delete per provider
and delete the item when the map empties. `turnUsername` is *not* a secret and
stays in `settings.json` beside the TURN URL.

## Data dir layout

```
<dataDir>/sync/devices.json    # public: paired peers, addresses, last seen, unpaired ids
<dataDir>/sync/secrets.json    # private: only where no keyring answered
<dataDir>/sync/settings/<id>.json  # per peer: precedence, agreed hashes
```

Backups skip `sync/` entirely (`writeBackup` passes `skipDir` to `archiveOf`):
a backup must not carry private keys, and a restore wipes the data directory
first — so `sync/` in a backup would silently unpair this device on every
restore. The identity key itself lives in the keyring where there is one, not
in `identity.json`, which holds only public facts. See "Backing it all up" in
`packages/entoli_app/lib/ui/settings/AGENTS.md` for what else the skip keeps
out of a backup.

**`AppConfig.ensureDirs` is what creates the directory**, beside `projects/`
and the prompt directories, and neither writer here makes it. That is not a
detail either could have kept to itself: the identity is written before the
registry on a fresh install, so whichever writes first would have had to make
it for the other, and both did — until one of them didn't and the app died in
`main` before a frame on Android, where there is no keyring to
write to instead. The restore path calls `ensureDirs` for the same reason, and
it is the only one that deletes `sync/` and unpacks nothing over it.

No migration entry: the chain is additive and nothing existing moved.
