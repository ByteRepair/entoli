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
last — see "A conversation does not fit in one frame" in `mirroring.md`.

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
2. **Internet relay** (`relay_signaler.dart`): see `signaling/AGENTS.md` — the relay room, the `RelayDial` seam and the LAN dialler's probing. Read it when changing either signaling transport.

Two devices that are paired have a third, the cloud account they share; see "Meeting through iCloud" in `cloud/AGENTS.md`.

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
repository and turns once attached, `PeerRequests` (`peer_requests.dart`; see
"Requests and their reply" in `mirroring.md`), and `ChatListing`, what the peers were last told this device has.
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

The `RelayDial` seam that keeps the hub off any rendezvous class, and the relay itself, are in `signaling/AGENTS.md`.

## Mirroring a chat

See `mirroring.md` — how a followed chat is mirrored, kept offline and written to, and how attachments, artifacts and plans cross. Read it when changing anything that mirrors a chat.

## Driving a turn from the other end

See `turns.md` — how a mirror drives a turn on the home device, the state it carries, and the two things a loopback channel will not tell you. The pairing secret's base64 handling is in `signaling/AGENTS.md`. Read it when changing driven turns or the turn protocol.

## Keeping a connection through the screen going dark

See `lifecycle.md` — the sync `BackgroundJob` and `SyncKeepAlive`. Read it when changing how a connection survives the screen going dark.

## The container's half of the hub

See `lifecycle.md` — `SyncHub.attach`, `isServing` and how the Sync page's device list is seeded. Read it when changing how `main` and the container wire the hub.

## What a device is called

See `devices.md` — where a device's name comes from and when a peer's or the user's name wins. Read it when changing how devices are named.

## Being dialled again

See `connection.md` — reconnect tokens, stale addresses, LAN discovery, auto-connect, attempts and disconnect. The reconnect probe and LAN dialler are in `signaling/AGENTS.md`. Read it when changing how paired devices reconnect.

## Meeting through iCloud

See `cloud/AGENTS.md` — the devices' own iCloud board, device cards, cloud pairing and dialling. Read it when changing iCloud sync.

## When something on the wire goes wrong

See `connection.md` — what is logged, and the liveness heartbeat that drops a dead peer. Read it when changing failure handling or timeouts.

## What the Sync page can do about a peer

See `devices.md` — Connect, disconnect, revoke, rename and `PairedDevicePage`. Read it when changing the Sync page or a peer's actions.

## The pairing flows as pages

See `pairing.md` — `PairingWindowPage`, `PairingJoinPage` and the pairing card's gate. Read it when changing the pairing screens.

## Keeping the profile and providers in step

See `settings.md` — `SettingsSync`, `mergeSettings` and how profile and providers are reconciled. Read it when changing settings sync.

## Secrets at rest

See `settings.md` — the secret store, the TURN password and provider keys. Read it when changing how secrets are stored.

## Data dir layout

See `settings.md` — what is under `<dataDir>/sync/`, what backups skip and `ensureDirs`. Read it when changing the sync data directory.
