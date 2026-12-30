# Sync protocol notes

See `AGENTS.md` for the sync overview and the list of the pieces. This is the
wire they speak over: what it guards against, the handshake, the peer
connection and the framing.

## The threat model and how it is answered

| Threat | Answer |
|---|---|
| Passive eavesdropping (Wi-Fi, ISP) | DTLS (mandatory in WebRTC, no opt-out) + app-layer libsodium `crypto_secretstream_xchacha20poly1305` on every message. Defense in depth: a libwebrtc regression leaks nothing readable. |
| Malicious signaling relay / TURN | Relays shuttle opaque ciphertext. After the handshake everything is AEAD — chat records, titles, even signaling envelopes — under keys the relay never sees. |
| MITM during pairing | The pairing secret travels out-of-band (QR / typed code, 128-bit). The handshake mixes it, as the key of a BLAKE2b hash (`crypto_generichash`), over the `crypto_kx` keys derived from both ephemeral X25519 keys; the transcript both sides sign carries both ephemeral and both Ed25519 identity keys. Both screens show the resulting SAS; an altered key changes it visibly. |
| Impersonation on reconnect | Each device has a persistent Ed25519 keypair. Peer keys are pinned in `devices.json`; reconnects verify the peer's identity via signed transcript, the handshake refuses an id that is not the hash of the signing key, and `requirePeerId` refuses a different key. |
| Stolen/replayed pairing payload | Pairing secrets are single-use for fresh pairs; reconnect tokens are derived per-pair. Channel keys are per-connection via ephemeral `crypto_kx` keys. |
| Message injection/replay/ordering | secretstream numbers every message in a direction; a replayed or reordered frame fails its tag. Role enforcement at dispatch disconnects on violation. |
| The cloud account's provider | iCloud holds public keys, signed, and SDP; the pairing secret is worked out from them on each device and never put there. A provider that swapped a whole card for one of its own would be paired with: comparing the fingerprints is what shows it. |
| Somebody else in the user's Apple Account | Not answered: with iCloud Sync on, a device signed in to the account is the user's. |
| Compromised paired device | Devices are individually revocable. Mirrors are RAM-only on the viewing device, and a chat kept offline is under `sync/`, which no backup carries and unpairing deletes. |

Key hygiene: secrets never enter logs, errors, or `conv.jsonl`. The first wire
message is the handshake itself — no plaintext `hello` before it.

## The handshake

`handshake.dart` runs over a fresh `ByteChannel` before any application
message. Three plaintext messages:

    initiator -> joiner  {"v","min","role":"i","id","pk","eph","name"}
    joiner -> initiator  {"v","min","role":"j", ...same..., "sig"}
    initiator -> joiner  {"v","min","role":"i","sig"}

Both sides sign the transcript (both version ranges, the agreed version, both
ephemeral keys, both identity keys, in fixed role order) with their Ed25519
identity key (`crypto_sign`). Channel keys are `crypto_kx` over the two ephemeral X25519
keys, under a BLAKE2b hash keyed by the pairing secret
(`crypto_generichash`); the pairing secret never crossed the network. The SAS
(sixteen base32 characters in four groups, eighty bits) is derived beside the
keys, keyed by the same secret, for human confirmation — two 40-bit integers
read out five bits at a time.

The handshake and the channel are all libsodium's, through `SyncCrypto`
(`crypto.dart`): the `Sodium` instance, the signing and exchange keys seeded
from the identity, and the one place `crypto_kx` roles are chosen. The identity
seed itself is still `package:cryptography`'s (`entoli_core`), and
`package:crypto` stays for plain hashes — device id, relay room, reconnect
token, LAN probe proof.

**`v` and `min` are the protocol versions a build speaks, and they are read
before anything else.** `SyncIdentity.protocolVersion` is the highest, bumped
by any change an older build could not read; `minProtocolVersion` is the
oldest it still speaks, raised with it when this build can no longer speak the
older one at all. The two devices use the highest version both ranges contain,
and both ranges and the agreed version are signed with the transcript, so a
build that only adds what an older one ignores still connects to a device that
has not updated yet. `parse` reads the range before any other field, so a peer whose range
does not meet ours is told it is a mismatch rather than what field it lacks;
the side that finds it sends back a bare `{"v","min","role"}` before giving
up, so the other side refuses too instead of timing out. Both throw
`ProtocolMismatchException`, whose message — "Protocol version mismatch, please
update Entoli on both devices" — is what the pairing page and the device's row
show.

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

`framing.dart` wraps a `ByteChannel` in libsodium's
`crypto_secretstream_xchacha20poly1305`: one stream each way, from the two keys
the handshake derived. The first message of a direction is its 24-byte header;
every message after it is one cipher message — the nonce, counter and tag the
library's own, on a 64-bit counter that never needs a rekey.

A message past 48KB is several cipher messages, the `continued` bit set in the
leading byte of all but the last — see "A conversation does not fit in one
frame" in `mirroring.md`. That leading byte is inside the encrypted plaintext,
so it is authenticated with the piece.

**Frames leave in the order they were handed over.** Sealing is asynchronous
and callers do not wait for each other — a turn publishes what it is doing
while the records it wrote are still going out — so `send` chains the
producers and the cipher messages chain onto `_sending`. Without that, two
sends in flight at once interleave, and the far end closes with
`FrameAuthenticationException` — which is also what a replayed, reordered or
spliced frame gets. `SecureChannel` exposes `sendJson` / `jsonIncoming` for the
NDJSON protocol; resource bytes ride `resourceChunk` messages as base64.
