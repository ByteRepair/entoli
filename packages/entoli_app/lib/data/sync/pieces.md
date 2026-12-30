# Sync pieces notes

See `AGENTS.md` for the sync overview and the list of what is in this
directory — the connection's pieces and the features, both ends of each.

## What the features share

What they share is `SyncHost` (`sync_host.dart`): the peers, this device's
repository and turns once attached, `PeerRequests` (`peer_requests.dart`; see
"Requests and their reply" in `mirroring.md`), and `ChatListing`, what the peers were last told this device has.
Following anything across reconnects is `Follows` (`follows.dart`): a chat, a
sub-agent's transcript and a project are each a set of keys asked for again
whenever the peer holding them is back, and the feature says how to ask.

## A feature's own messages

**A feature takes its own messages.** Each is a `SyncFeature`, whose
`handle` switches over the arms it is given and decides which of them hold up
what that peer sent next: one it leaves running is a deliberate exception,
said beside it. `SyncHub._featureFor` is the table of which arm goes to
which feature, and is exhaustive, so a new arm still stops the build until it
is given to one. The chat's log is not a settings document: the table sends
its arms to the mirroring. The connection's own arms — ping, a reply, a chunk,
the listing that three features read — `_dispatch` answers itself.

## The decisions above the wire

`PeerConnections` owns the three decisions above the wire:

- **Who speaks first.** Handshake initiator = `!weOffered`, per route.
- **Who may dial again.** A pairing window arms its one-time code; every
  completed pair also arms a reconnect token derived from the pair's secret
  under its own label — not as the relay room's name — so paired devices
  redial without re-pairing while the app's server is up, and a proof of the
  token is what an offer carries.
- **What the relay learns.** Nothing readable. Rooms are derived from pairing
  secrets; SDP blobs are opaque; channel keys come from material that never
  crossed any network.

## SyncHub in the app

`SyncHub` lives in `AppSession`, torn down in `dispose` beside the sweep and
the backend. It is built in `main` after the config and store, reads settings
through a closure deferred to the container, and is injected via
`syncHubProvider` (throw-unimplemented, overridden in main, faked in tests).
