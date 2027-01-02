# Sync tests

The shared harness and the fake clock rules are in
`packages/entoli_app/test/AGENTS.md`; the rest of the data tests are in
`packages/entoli_app/test/data/AGENTS.md`.

## What the wire is not tested against

Everything above the transport is exercised on a loopback `ByteChannel` —
`data/sync/sync_hub_pair_test.dart` stands two real hubs on one. The rendezvous
under it binds nothing either. What each half of it decides is separated from
the socket that carries it: `SignalingRoutes` is the LAN rendezvous and
`SignalingServer` is that plus `HttpServer`; `RelayRooms` is the relay's
forwarding and `RelayServer` is that plus a WebSocket. So
`domain/sync/signaling_routes_test.dart` and the rooms half of the root's
`test/data/sync/relay_signaling_test.dart` drive the shipped decisions directly,
and `lan_signaler_test.dart` puts the real client in front of the real routes
over a `MockClient`, which keeps both halves checked against each other.

**No test binds the well-known port.** It is a port on whichever machine runs
the suite, already taken whenever an Entoli happens to be running there —
which is how this was found. The one exception is
`test/core/platform/signaling_server_test.dart`, which starts a
`SignalingServer(preferredPort: 0)` on an ephemeral port to cover binding again
after iOS takes the listener, and the health reply.

What that costs is the socket adapters, and it is worth being plain about:
**`RelayServer` is covered by nothing, and `SignalingServer` by little.** The
LAN one's fallback to an ephemeral port and the translation of a
`SignalingReply` into an `HttpResponse` — headers, status, body, and the 500
an exception turns into — are uncovered. The relay one is the WebSocket
upgrade and `_SocketPeer`; `RelaySignaler.connect` is uncovered for the same
reason. Master ran both halves over a real socket and valued exactly this;
what replaced it checks the decisions on both sides of the wire and takes the
wire itself on trust. A change to either adapter is a change nothing will
catch, so read it twice.

Nothing else dials. `testSyncHub` hands the hub a `FakeRelaySignaling` unless
a test names its own, so a `syncRelayUrl` in a settings fixture is a string
the page reads rather than a host to look up. It used to be a real dial: the
Sync page's relay test resolved `relay.example.com`, and whether it passed
depended on how fast that failed.

**The WebRTC data channel itself has no automated coverage**, and cannot have
any under `flutter test`: `flutter_webrtc` (`entoli_sync_transport`) is a
native plugin, so a peer connection needs an engine with the plugin registered
and the Dart VM has neither. `testSyncHub` binds a `PeerLinkFactory` that
throws. It is confirmed by hand, between two running instances.

That gap has already cost a bug every loopback test passed; it is written up in
`packages/entoli_app/lib/data/sync/turns.md`. Anything changed in `framing.dart`
or in `SyncHub._establish` is worth confirming between two instances before it
is believed.
