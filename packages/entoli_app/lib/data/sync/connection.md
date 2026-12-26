# Sync connection notes

See `AGENTS.md` for the sync overview and `signaling/AGENTS.md` for the LAN dialler.

## Being dialled again

Two things have to be true for a paired device to reconnect, and neither was.

**Somebody has to answer.** `ensureReady` arms a reconnect token per paired
device, which lets the offer past the signaling server — but the subscription
that answers offers was started only by `startPairingWindow`. With no window
open there was nothing listening, so the offer was accepted and never replied
to, and the dialling side waited out its timeout. The subscription now lives
as long as the server does. An offer carries the proof of the token it came in
under (the token itself stays off the wire, as below), which is the only thing
in the request that says which pair it is: that decides the secret its
handshake runs against, and that it is a reconnect at all rather than a
stranger to show a code to.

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

The LAN dialler's probing — a dead address costing seconds, not the dial — is in `signaling/AGENTS.md`.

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

**The token goes only to a host that proves it holds it, and never crosses the
wire.** Whoever is on the network hears a broadcast, café Wi-Fi or a carrier's
10/8, and a stale saved address may now be someone else's, while the token
admits offers at the peer. So the token is derived from the pair's secret
under its own label (`ReconnectToken`), not as the relay room's name
(`RelaySignaler.roomFor`), and a reconnect's probe, over HTTP as
`POST /entoli/probe` or in the broadcast, is a fresh nonce and an HMAC of it
under the token (`SignalingRoutes.probeFor`); the host answers, with its own
HMAC under a different label, only for a token it holds, and the dialler
checks that before the offer is sent. The offer carries the probe's nonce and
an HMAC of the nonce and SDP under the token (`offerProof`), not the token, so
an observer learns a proof for one probe and one offer, not the token: it
cannot find the relay room or make an offer of its own, and an offer it
captured can be replayed but fails its handshake without the pairing secret.
An impostor learns an HMAC over a random nonce, and a host that answers nobody
else is no use for reflecting traffic. A host that answers the probe 404 is a
build from before it, and with nothing else reached the dial says so as a
version mismatch. Pairing by code still probes `/entoli/health`: there is no
token yet, and the code came by the QR.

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
