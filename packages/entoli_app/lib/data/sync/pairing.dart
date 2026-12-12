import "dart:async";

import "package:flutter/foundation.dart";
import "package:http/http.dart" as http;

import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/sync/channel.dart";
import "package:entoli_core/model/sync/cloud_board.dart";
import "package:entoli_core/model/sync/devices.dart";
import "package:entoli_core/model/sync/identity.dart";
import "package:entoli_core/model/sync/lan_signaling.dart";
import "package:entoli_core/model/sync/peer_link.dart";
import "package:entoli_core/model/sync/protocol.dart";
import "package:entoli_core/model/sync/relay_signaling.dart";

import "../tls.dart";
import "cloud/cloud_sync.dart";
import "connections.dart";
import "first_contact.dart";
import "meeting.dart";
import "peers.dart";
import "redial.dart";
import "signaling/relay_signaler.dart";

export "first_contact.dart" show PairingActivity, PairingStage;

/// Everything two Entolis do together before there are chats involved: find
/// each other, prove who they are, and stay reachable. It is three pieces —
/// [PeerConnections], which every route ends in, [FirstContact] and
/// [Redial] — and this is where they are put together and where an offer
/// that reached this device is handed to the one it is for.
///
/// Nothing here knows what a chat is. A peer that reaches the end of a
/// connection is handed to `onReady`, and everything it then says goes to
/// `onMessage`, which is where the halves that do know begin.
class SyncPairing {
  SyncPairing({
    required SyncIdentity identity,
    required DeviceRegistry registry,
    required AppSettings Function() settings,
    String? Function()? turnPassword,
    required SyncPeers peers,
    required LanSignaling? Function() lanSignaling,
    required PeerLinkFactory createLink,
    required void Function(LivePeer peer, SyncMessage message) onMessage,
    required void Function(String deviceId) onPeerGone,
    required Future<void> Function(LivePeer peer) onReady,
    CloudBoard? cloudBoard,
    String? hostname,
    http.Client? client,
    RelayDial? relayDial,
  }) {
    _connections = PeerConnections(
      identity: identity,
      registry: registry,
      settings: settings,
      turnPassword: turnPassword ?? () => null,
      peers: peers,
      lanFactory: lanSignaling,
      createLink: createLink,
      relayDial: relayDial ?? RelaySignaler.connect,
      client: client ?? tlsClient(),
      hostname: hostname,
      onOffer: _answer,
      onMessage: onMessage,
      onPeerGone: onPeerGone,
      onReady: onReady,
    );
    cloud = cloudBoard == null
        ? null
        : CloudSync(
            board: cloudBoard,
            identity: identity,
            registry: registry,
            enabled: () => settings().icloudSync,
            deviceName: () => deviceName,
            onPaired: ensureReady,
            onOffer: (offer) => _redial.answerFromCloud(offer),
          );
    _firstContact = FirstContact(_connections, settings);
    _redial = Redial(_connections, registry, peers, settings, cloud);
  }

  late final PeerConnections _connections;
  late final FirstContact _firstContact;
  late final Redial _redial;

  /// The way to the user's own devices over their cloud account, where the
  /// platform has one.
  late final CloudSync? cloud;

  /// The pairing happening right now, if any.
  ValueNotifier<PairingActivity?> get activity => _firstContact.activity;

  String get deviceName => _connections.deviceName;
  String get defaultDeviceName => _connections.defaultDeviceName;

  Future<void> ensureReady() => _connections.ensureReady();
  Future<void> relisten() => _connections.relisten();

  // First contact.
  Future<PairingActivity> startPairingWindow() => _firstContact.startWindow();
  void cancelPairingWindow() => _firstContact.cancelWindow();
  void cancelPairing() => _firstContact.cancel();
  Future<String?> pairWith(String text) => _firstContact.pairWith(text);
  Future<String> createManualInvite() => _firstContact.createInvite();
  void cancelManualInvite() => _firstContact.cancelInvite();
  void confirmPairing(bool ok) => _firstContact.confirmed(ok);

  // A paired device.
  Future<void> connect(String deviceId) => _redial.connect(deviceId);
  void connectAll() => _redial.connectAll();
  Future<void> dial(String deviceId) => _redial.dial(deviceId);
  Future<void> disconnect(String deviceId) => _redial.disconnect(deviceId);
  Future<void> forgetDevice(String deviceId) => _redial.forget(deviceId);
  bool admitsReconnect(String psk) => _connections.admits(psk);

  /// An offer the signaling server let in. A token names a pair, whose
  /// handshake is pinned to that device's key; one without is a stranger's,
  /// answered only while a window is open.
  void _answer(IncomingOffer offer, LanSignaling server) {
    final pair = _connections.pairOf(offer.token);
    void reply(String sdp) => server.postAnswer(offer.id, sdp);
    final answered = pair == null
        ? _firstContact.answer(offer.sdp, reply)
        : _redial.answer(pair.deviceId, pair.psk, offer.sdp, reply);
    unawaited(
      answered?.catchError((Object error) {
        if (pair == null) return _firstContact.failed(error);
        logFailure("sync", "answering an offer failed", error);
      }),
    );
  }

  /// The codes gate, driven directly: a test pins its refusal rather than
  /// racing a handshake to reach it.
  Future<bool> confirmGateForTest(
    String sas,
    String peerName, {
    required bool isNew,
  }) async => !isNew || await _firstContact.confirm(sas, peerName);

  /// The tail every route ends in, over a [link] a test supplies.
  Future<void> establishForTest({
    required ByteChannel link,
    required bool weOffered,
    required String psk,
    String? knownDeviceId,
  }) {
    if (knownDeviceId != null) {
      return _redial.establishForTest(
        knownDeviceId,
        link,
        weOffered: weOffered,
        psk: psk,
      );
    }
    // Every real route opens the card before the handshake.
    _firstContact.activity.value = const PairingActivity();
    return _connections.establish(
      link: link,
      weOffered: weOffered,
      meeting: FirstPairing(psk, _firstContact),
    );
  }

  Future<void> dispose() async {
    cancelPairingWindow();
    _redial.dispose();
    await _connections.dispose();
  }
}
