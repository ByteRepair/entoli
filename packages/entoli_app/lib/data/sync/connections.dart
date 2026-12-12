import "dart:async";

import "package:http/http.dart" as http;

import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/sync/channel.dart";
import "package:entoli_core/model/sync/devices.dart";
import "package:entoli_core/model/sync/identity.dart";
import "package:entoli_core/model/sync/lan_signaling.dart";
import "package:entoli_core/model/sync/peer_link.dart";
import "package:entoli_core/model/sync/protocol.dart";
import "package:entoli_core/model/sync/relay_signaling.dart";

import "framing.dart";
import "handshake.dart";
import "meeting.dart";
import "peers.dart";
import "signaling/lan_signaler.dart";
import "signaling/relay_signaler.dart";

/// Sends the answer to an offer back the way the offer came.
typedef Reply = FutureOr<void> Function(String answer);

/// What a route swaps SDP over, given a way to create the link once it has
/// somebody to swap it with; says which side offered and, where it dialled
/// an address, the one that answered.
typedef Negotiation =
    Future<({bool weOffered, String? address})> Function(
      Future<PeerLink> Function() createLink,
    );

/// Opening a connection to another device, whichever route found it, and
/// filing the peer at its end: the handshake, the codes compared for a first
/// pairing, the hello, and the record kept of the pair.
///
/// It decides who speaks first — the handshake initiator is always the
/// WebRTC *answer* side, so no extra message is needed whatever the route —
/// and who may dial in again: a completed pair arms a reconnect token derived
/// from its secret, while the signaling server is up.
class PeerConnections {
  PeerConnections({
    required this.identity,
    required this.registry,
    required this._settings,
    required this._turnPassword,
    required this._peers,
    required this._lanFactory,
    required this._createLink,
    required this._relayDial,
    required this._client,
    required this._hostname,
    required this._onOffer,
    required this._onMessage,
    required this._onPeerGone,
    required this._onReady,
  });

  final SyncIdentity identity;
  final DeviceRegistry registry;
  final AppSettings Function() _settings;

  /// The TURN credential, read from the secret store per ICE config: an edit
  /// reaches the next dial.
  final String? Function() _turnPassword;
  final SyncPeers _peers;
  final LanSignaling? Function() _lanFactory;

  /// Opens the peer connection every route negotiates over — WebRTC in a
  /// running app, bound in `main`.
  final PeerLinkFactory _createLink;
  final RelayDial _relayDial;
  final http.Client _client;

  /// What the machine calls itself, where it has a name. Passed in so a test
  /// can name the machine.
  final String? _hostname;

  /// An offer the signaling server let in, to be answered.
  final void Function(IncomingOffer offer, LanSignaling server) _onOffer;
  final void Function(LivePeer peer, SyncMessage message) _onMessage;
  final void Function(String deviceId) _onPeerGone;
  final Future<void> Function(LivePeer peer) _onReady;

  LanSignaling? _serverInstance;
  StreamSubscription<IncomingOffer>? _offers;

  /// Reconnect token to the pair it belongs to, so an offer arriving under a
  /// token is answered with that pair's secret.
  final _reconnects = <String, ({String deviceId, String psk})>{};

  /// The LAN server, created once and kept, so its port, armed code and
  /// tokens survive across calls. Null where this platform cannot listen.
  LanSignaling? get server => _serverInstance ??= _lanFactory();

  // --------------------------------------------------------------- naming

  /// What the other device files this one under.
  String get deviceName => _settings().deviceName ?? defaultDeviceName;

  /// What it would be called with nothing set: the machine's own name where
  /// there is one, and four characters of the key's digest otherwise, which
  /// at least cannot collide. Its own getter because the Sync page's hint
  /// goes on saying what the default is after a name has been typed over it.
  ///
  /// Four rather than five of the grouped fingerprint, whose next character
  /// is the group's space; and [SyncIdentity.digest]'s, so a regrouped
  /// presentation would not change what a nameless machine announces.
  String get defaultDeviceName =>
      _hostname ?? "Entoli ${identity.digest.substring(0, 4)}";

  // ------------------------------------------------------------ listening

  /// Starts listening for reconnects, so a device that has paired once can
  /// be dialled again after a restart without opening a window first. Cheap
  /// where nothing is paired: the server never starts.
  Future<void> ensureReady() async {
    // Read once: the file registry re-reads and re-parses on every call.
    final devices = await registry.list();
    for (final device in devices) {
      final secret = await registry.pairingSecret(device.id);
      if (secret != null) {
        _reconnects[RelaySignaler.roomFor(secret)] = (
          deviceId: device.id,
          psk: secret,
        );
      }
    }
    // Before the early return: a device with no pairings starts no server,
    // and still has a list of paired devices to draw.
    _peers.publish(devices);
    final server = this.server;
    if (server == null || devices.isEmpty) return;
    await server.start();
    for (final token in _reconnects.keys) {
      server.allowReconnect(token);
    }
    watchOffers(server);
  }

  /// Listening again, where the system closed the listener under the app;
  /// nothing where it is open or nothing is paired.
  Future<void> relisten() async {
    if (_reconnects.isNotEmpty) await server?.start();
  }

  /// Answers offers for as long as the server is up, not only while a
  /// pairing window is open: a paired device redialling arrives with a
  /// reconnect token and no window in sight, and with nothing subscribed
  /// every reconnect waited out the dialling side's timeout.
  void watchOffers(LanSignaling server) {
    _offers?.cancel();
    _offers = server.offers.listen((offer) => _onOffer(offer, server));
  }

  /// The pair an offer's [token] names, or null for a stranger's offer.
  ({String deviceId, String psk})? pairOf(String? token) =>
      token == null ? null : _reconnects[token];

  /// Whether a device holding [psk] would be let in again. False after a
  /// revoke, which is the whole point of one.
  bool admits(String psk) =>
      _reconnects.containsKey(RelaySignaler.roomFor(psk));

  void _allowReconnect(String deviceId, String psk) {
    final token = RelaySignaler.roomFor(psk);
    _reconnects[token] = (deviceId: deviceId, psk: psk);
    server?.allowReconnect(token);
  }

  void refuseReconnect(String psk) {
    final token = RelaySignaler.roomFor(psk);
    _reconnects.remove(token);
    server?.refuseReconnect(token);
  }

  // --------------------------------------------------------------- routes

  /// The public STUN servers every ICE config starts from.
  static const defaultStun = [
    "stun:stun.l.google.com:19302",
    "stun:stun1.l.google.com:19302",
  ];

  List<Map<String, Object>> iceServers() {
    final servers = [
      for (final url in defaultStun) {"urls": url},
    ];
    final turn = _settings().turnUrl;
    if (turn != null && turn.isNotEmpty) {
      servers.add({
        "urls": turn,
        "username": ?_settings().turnUsername,
        "credential": ?_turnPassword(),
      });
    }
    return servers;
  }

  /// A fresh link for a route that negotiates by hand.
  Future<PeerLink> createLink() => _createLink(iceServers: iceServers());

  /// Answers [sdp], an offer that reached this device, with the reply going
  /// back the way it came.
  Future<void> answerOffer(String sdp, Meeting meeting, Reply reply) =>
      open(meeting, (createLink) async {
        final link = await createLink();
        await reply(await link.answer(sdp));
        return (weOffered: false, address: null);
      });

  /// A dial over a local network.
  Future<void> dialOverLan({
    required List<String> addresses,
    required Meeting meeting,
    String code = "",
    String token = "",
  }) => open(meeting, (createLink) async {
    late final PeerLink link;
    final (:answer, :address) = await LanSignaler(client: _client).exchange(
      addresses: addresses,
      code: code,
      token: token,
      offer: () async {
        meeting.reached();
        link = await createLink();
        return link.offer();
      },
    );
    await link.acceptAnswer(answer);
    return (weOffered: true, address: address);
  });

  /// A meeting in the relay room its secret names. Both ends must be there
  /// around the same moment: the room exists while both are in it.
  Future<void> dialViaRelay(
    String relayUrl,
    Meeting meeting, {
    required bool weOffer,
  }) async {
    final room = await _relayDial(
      relayUrl: relayUrl,
      room: RelaySignaler.roomFor(meeting.psk),
      role: weOffer ? "i" : "j",
    );
    try {
      meeting.closeOnStop(room.close);
      await open(meeting, (createLink) async {
        if (weOffer) {
          final link = await createLink();
          await room.send({"offer": await link.offer()});
          final message = await room.waitFor("answer");
          await link.acceptAnswer(message["answer"] as String);
        } else {
          final message = await room.waitFor("offer");
          final link = await createLink();
          await room.send({
            "answer": await link.answer(message["offer"] as String),
          });
        }
        return (weOffered: weOffer, address: null);
      });
    } finally {
      unawaited(room.close());
    }
  }

  /// Joins a relay room to wait in, for a route that answers what arrives.
  Future<RelaySignaling> joinRelay(String relayUrl, String psk) => _relayDial(
    relayUrl: relayUrl,
    room: RelaySignaler.roomFor(psk),
    role: "i",
  );

  /// Opens the connection [negotiate] swaps the SDP for. The link is created
  /// only once the route asks for it, so a dial that reaches nobody opens no
  /// peer connection.
  Future<void> open(Meeting meeting, Negotiation negotiate) async {
    PeerLink? link;
    Future<PeerLink> create() async {
      final created = link = await createLink();
      meeting.closeOnStop(created.close);
      return created;
    }

    try {
      final (:weOffered, :address) = await negotiate(create);
      await establish(
        link: await link!.open(),
        weOffered: weOffered,
        meeting: meeting,
        address: address,
      );
    } catch (_) {
      await link?.close();
      rethrow;
    }
  }

  // --------------------------------------------------------- the channel

  /// The tail of every route: handshake across the open data channel, the
  /// codes compared for a first pairing, hello, and filing the peer.
  Future<void> establish({
    required ByteChannel link,
    required bool weOffered,
    required Meeting meeting,
    String? address,
  }) async {
    final psk = meeting.psk;
    final handshake = Handshake(identity, pairingSecret: psk, name: deviceName);
    SecureChannel? channel;
    try {
      channel = await SecureChannel.open(
        link,
        handshake: handshake,
        initiator: !weOffered,
      );
      channel.listen();
      final peer = handshake.peer!;
      if (meeting case Reconnect(:final deviceId)) {
        handshake.requirePeerId(deviceId);
      }

      // The codes are compared before anything is read or sent. What the
      // other side sends once *its* human has confirmed is held by the
      // channel until the reader below attaches; it cost four bugs to stop
      // needing care here, see the framing.
      if (meeting case FirstPairing(
        :final card,
      ) when !await card.confirm(handshake.sas!, peer.name)) {
        throw const HandshakeException("the codes did not match");
      }

      final deviceId = peer.id;
      // A name is for showing only: the one the peer gives now replaces the
      // one it gave before, unless the user named it here.
      var peerDevice = await registry.byId(deviceId);
      if (peerDevice?.announcing(peer.name) case final named?
          when named != peerDevice) {
        peerDevice = named;
        await registry.add(named);
      }
      final live = LivePeer(
        channel,
        deviceId: deviceId,
        deviceName: (peerDevice?.name.isNotEmpty ?? false)
            ? peerDevice!.name
            : peer.name,
        onClose: () => _onPeerGone(deviceId),
      );
      final hello = _pump(live, channel);

      await channel.sendJson({
        "t": "hello",
        "id": identity.id,
        "name": deviceName,
        // Where this device can be dialled back, if it listens at all. Only
        // the side that dialled knows the other's address otherwise.
        "addrs": await _dialbackAddresses(),
      });
      final reply = await hello.timeout(const Duration(seconds: 15));

      final device =
          peerDevice ??
          PairedDevice(
            id: deviceId,
            name: live.deviceName,
            publicKey: peer.publicKeyB64,
            addedAt: DateTime.now(),
          );
      // A first pairing's secret is the pair's, over a record this side kept
      // too: keeping the old one admitted the old token after a restart,
      // which the other side, having forgotten it, no longer sends.
      if (meeting is FirstPairing) {
        final old = await registry.pairingSecret(deviceId);
        if (old != null && old != psk) refuseReconnect(old);
        await registry.setPairingSecret(deviceId, psk);
      }
      if (peerDevice == null) await registry.add(device);
      // The address dialled first, since it answered, then every one the
      // peer gave: on the side that was dialled, those are all there are.
      await registry.markSeen(
        deviceId,
        addresses: {
          ?address,
          ...?(reply["addrs"] as List<Object?>?)?.cast<String>(),
        }.toList(),
      );

      meeting.check();
      _peers.adopt(live);
      _peers.setStatus(deviceId, PeerStatus.online, name: device.name);
      await _onReady(live);

      // From here on, this pair can redial without a window.
      _allowReconnect(deviceId, psk);
      if (meeting case FirstPairing(:final card)) {
        // And this device listens for one, which before a pairing it had no
        // reason to be doing.
        unawaited(ensureReady());
        card.paired(live.deviceName);
      }
    } catch (error) {
      logFailure("sync", "could not establish a channel", error);
      await channel?.close();
      if (meeting case FirstPairing(:final card)) card.failed(error);
      rethrow;
    }
  }

  /// Reads [channel] into [live]: the hello first, which completes what this
  /// returns, then every message in order.
  Future<Map<String, dynamic>> _pump(LivePeer live, SecureChannel channel) {
    final deviceId = live.deviceId;
    final hello = Completer<Map<String, dynamic>>();
    live.handle = (message) => _onMessage(live, message);
    live.pump = channel.jsonIncoming.listen(
      (json) {
        // The hello is not a [SyncMessage]: it is the name and dial-back
        // addresses either side sends before speaking the protocol at all.
        if (!hello.isCompleted) {
          if (json["t"] == "hello") hello.complete(json);
          return;
        }
        try {
          live.enqueue(SyncMessage.fromJson(json));
        } catch (error) {
          // A frame that does not parse is a broken peer; drop the link
          // rather than guess at what it meant.
          logFailure("sync", "unreadable frame from $deviceId", error);
          unawaited(live.close());
        }
      },
      // A peer gone mid-exchange fails the hello too, or this side waits out
      // the timeout for an answer that can no longer come.
      onError: (Object error) {
        logFailure("sync", "link to $deviceId failed", error);
        if (!hello.isCompleted) hello.completeError(error);
        unawaited(live.close());
      },
      onDone: () {
        if (!hello.isCompleted) {
          hello.completeError(const ChannelClosedException());
        }
        unawaited(live.close());
      },
    );
    return hello.future;
  }

  /// Every host:port a peer could dial this device back on, empty where it is
  /// not listening.
  Future<List<String>> _dialbackAddresses() async {
    final server = this.server;
    if (server == null) return const [];
    final port = server.port ?? await server.start();
    return [for (final host in await server.addresses()) "$host:$port"];
  }

  Future<void> dispose() async => _serverInstance?.close();
}
