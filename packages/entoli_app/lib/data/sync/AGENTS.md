# Sync: paired devices, live mirrors, driving a chat from the other end

Two Entoli devices pair over a QR or typed code, open a WebRTC data channel
between them, and one mirrors the other's chats or drives them remotely.
Commands always run on the chat's home device; a mirror only types, prompts
and approves. The exception is a chat kept offline while that device is away.

## The threat model and how it is answered

See `protocol.md` — every threat and sync's answer, what is not answered, and
key hygiene. Read it when changing the handshake or anything carrying a secret.

## The handshake

See `protocol.md` — the plaintext messages, the signed transcript, `crypto_kx`
keys, the SAS and protocol version negotiation. Read it when changing the
handshake or `protocolVersion`.

## The peer connection

See `protocol.md` — `PeerLink`/`ByteChannel`, the `PeerLinkFactory` and the
ICE servers. Read it when changing how a peer connection is made.

## The framing layer

See `protocol.md` — secretstream per direction, 48KB pieces, frame ordering
and `SecureChannel`. Read it when changing `framing.dart`.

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
  `SettingsSync` (`settings_sync.dart`; each pair's ledger is
  `settings_ledger.dart`), each the same way.

The host the features share, how a feature takes its own messages,
`PeerConnections`' three decisions above the wire and `SyncHub` in the app are
in `pieces.md`.

The `RelayDial` seam that keeps the hub off any rendezvous class, and the relay itself, are in `signaling/AGENTS.md`.

## Mirroring a chat

See `mirroring.md` — how a followed chat is mirrored, kept offline and written to, and how attachments, artifacts and plans cross. Read it when changing anything that mirrors a chat.

## Driving a turn from the other end

See `turns.md` — how a mirror drives a turn on the home device, the state it carries, and the one thing a loopback channel will not tell you. The pairing secret's base64 handling is in `signaling/AGENTS.md`. Read it when changing driven turns or the turn protocol.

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

## The settings documents

See `settings.md` — how a settings document crosses as `dataOffer` and `dataWrite`, and what the owner refuses. Read it when changing either.

## Secrets at rest

See `storage.md` — the secret store, the TURN password and provider keys. Read it when changing how secrets are stored.

## Data dir layout

See `storage.md` — what is under `<dataDir>/sync/`, what backups skip and `ensureDirs`. Read it when changing the sync data directory.
