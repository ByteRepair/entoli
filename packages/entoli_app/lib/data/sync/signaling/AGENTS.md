# Signaling: the relay and the LAN dialler

See `../AGENTS.md` for the sync overview, the handshake and the framing layer, and
"Two rendezvous transports" in `../AGENTS.md` for the LAN server and the QR payload.

## The relay

**Internet relay** (`relay_signaler.dart`): both sides dial a user-supplied
`wss://` URL and join the same room — derived from the pairing secret's
SHA-256, so the relay learns nothing. A reference relay is
`tool/sync/sync_relay_server.dart`.

Neither rendezvous is named by the hub. The LAN server arrives as a factory
that answers null where a platform cannot listen, and the relay as a
`RelayDial` returning the `RelaySignaling` the room is read through —
`RelaySignaler.connect` in a running app. The interface is what lets a test
open a pairing window without a socket under it; the concrete class is still
what `roomFor` lives on, which is a hash rather than a connection.

## The LAN dialler

**A dead address costs seconds, not the dial.** A device has addresses on
networks the other is not on — a LAN seen from a tailnet, a docker bridge —
and those drop rather than refuse. Tried in turn under the offer's 45s, two of
them outlasted the host's 30s patience before the one that worked was reached,
which is what "sync does not work over Tailscale" was. `LanSignaler` probes
every address's health route at once for 3s and posts the offer to those that
answered, one at a time in the order they did: one at a time because a host
reachable on two addresses would otherwise answer one reconnect twice.

A host that answers the probe 404 is a build from before it, and with nothing else
reached the dial says so as a version mismatch (`LanSignaler`). The probe itself,
which proves a host holds the token, is "The token goes only to a host that proves
it holds it" in `../connection.md`.

## The pairing secret is not a valid base64 length

`generatePsk` is 32 random bytes as base64url with the padding stripped, so a
secret fits a QR without an `=` in it — 43 characters, which is not a multiple
of four. `base64Decode` refuses that outright, so the handshake normalises
first. Every literal anyone reached for in a test happened to be a length the
strict decoder accepted, which is why no test found it and the first real
pairing did.
