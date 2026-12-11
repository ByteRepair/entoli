import "dart:async";

import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/sync/channel.dart";
import "package:entoli_core/model/sync/devices.dart";
import "package:entoli_core/model/sync/lan_signaling.dart";

import "attempts.dart";
import "cloud/cloud_signal.dart";
import "cloud/cloud_sync.dart";
import "connections.dart";
import "meeting.dart";
import "peers.dart";
import "signaling/lan_signaler.dart" show SignalingException;
import "signaling/relay_signaler.dart";

/// Reaching a device already paired, and being reached by one: one attempt
/// per device at a time, each route tried in turn until one connects it.
class Redial {
  Redial(
    this._connections,
    this._registry,
    this._peers,
    this._settings,
    this._cloud,
  );

  final PeerConnections _connections;
  final DeviceRegistry _registry;
  final SyncPeers _peers;
  final AppSettings Function() _settings;
  final CloudSync? _cloud;

  final _attempts = Attempts();

  /// The user's Connect: a dial said on the device's row as it goes, and
  /// one that may wake it.
  Future<void> connect(String deviceId) async {
    if (_peers.hasLive(deviceId)) return;
    _peers.setStatus(deviceId, PeerStatus.connecting);
    try {
      await dial(deviceId, wakes: true);
    } catch (error) {
      // One sentence, said twice: the row keeps the reason and the caller
      // throws it with the device's name on the front.
      _peers.setStatus(deviceId, PeerStatus.error, error: "$error");
      final name = _peers.states.value[deviceId]?.name ?? deviceId;
      throw SignalingException("Could not connect to $name: $error");
    }
  }

  /// [connect] for every device not connected already, each one's row
  /// saying how its own went.
  void connectAll() {
    for (final peer in _peers.states.value.values) {
      if (!peer.status.isEngaged) connect(peer.deviceId).ignore();
    }
  }

  /// Dial a paired device again, or join the attempt already under way. Its
  /// status moves only once it is online, or as what called the dial set it.
  Future<void> dial(String deviceId, {bool wakes = false}) async {
    if (_peers.hasLive(deviceId)) return;
    await _attempts.dial(deviceId, _dialRoutes, wakes: wakes);
  }

  /// Ends the connection to [deviceId], or the attempt at one, until either
  /// device's user asks for it again.
  Future<void> disconnect(String deviceId) async {
    _attempts.cancel(deviceId);
    await _peers[deviceId]?.hangUp();
    _peers.setStatus(deviceId, PeerStatus.disconnected);
  }

  /// Unpairs [deviceId]. The secret is read before the registry loses it:
  /// the token derived from it is what admits the device, and clearing
  /// everything *except* that left a revoked device still dialling in, and
  /// still being answered, until something restarted.
  Future<void> forget(String deviceId) async {
    _attempts.cancel(deviceId);
    final secret = await _registry.pairingSecret(deviceId);
    if (secret != null) _connections.refuseReconnect(secret);
    await _registry.remove(deviceId);
  }

  void dispose() => _attempts.cancelAll();

  // ------------------------------------------------------- being dialled

  /// Answers [deviceId]'s offer, unless this device's own dial to it is the
  /// one that stands.
  Future<void> answer(String deviceId, String psk, String sdp, Reply reply) =>
      _attempts.answer(
        deviceId,
        (attempt) =>
            _connections.answerOffer(sdp, Reconnect(attempt, psk), reply),
        ourDialStands: _leads(deviceId),
      );

  /// Answers a dial over the cloud account the two share.
  Future<void> answerFromCloud(CloudOffer offer) async {
    final psk = await _registry.pairingSecret(offer.deviceId);
    if (psk == null) return;
    await answer(offer.deviceId, psk, offer.sdp, offer.reply);
  }

  /// The tail of a reconnect over [link], with no route under it.
  Future<void> establishForTest(
    String deviceId,
    ByteChannel link, {
    required bool weOffered,
    required String psk,
  }) => _attempts.dial(
    deviceId,
    (attempt) => _connections.establish(
      link: link,
      weOffered: weOffered,
      meeting: Reconnect(attempt, psk),
    ),
  );

  // -------------------------------------------------------------- routes

  /// Which of two paired devices goes first where both could: the same one
  /// seen from either end.
  bool _leads(String deviceId) =>
      _connections.identity.id.compareTo(deviceId) > 0;

  /// Tries each way to a paired device until one connects it.
  Future<void> _dialRoutes(Attempt attempt) async {
    final deviceId = attempt.deviceId;
    final device = await _registry.byId(deviceId);
    final secret = await _registry.pairingSecret(deviceId);
    if (device == null || secret == null) {
      throw SignalingException("$deviceId was never paired here");
    }
    final meeting = Reconnect(attempt, secret);
    final token = RelaySignaler.roomFor(secret);
    Object failure = const SignalingException(
      "no known address or relay for this device",
    );
    for (final route in [
      // Where it was last seen, each on the port it was seen on and the one
      // it would normally be on, where a device that simply restarted is.
      () => _dialKnown(meeting, token, [
        for (final address in device.addresses) ...[
          address,
          "${address.substring(0, address.lastIndexOf(":"))}"
              ":$preferredSignalingPort",
        ],
      ]),
      // Where those have all gone stale, whoever answers a broadcast for
      // this pair: asking takes two seconds.
      () async => _dialKnown(meeting, token, [
        ...?await _connections.server?.discover(token),
      ]),
      () => _dialViaCloud(meeting),
      // Both ends must be dialling around the same moment: the room exists
      // while both are in it.
      () async {
        final relayUrl = _settings().syncRelayUrl ?? "";
        if (relayUrl.isEmpty) return false;
        await _connections.dialViaRelay(
          relayUrl,
          meeting,
          weOffer: _leads(deviceId),
        );
        return true;
      },
    ]) {
      attempt.check();
      try {
        if (await route()) return;
      } catch (error) {
        failure = error;
      }
    }
    throw failure;
  }

  /// Dials a paired device at [addresses]. False where there are none.
  Future<bool> _dialKnown(
    Reconnect meeting,
    String token,
    List<String> addresses,
  ) async {
    meeting.check();
    if (addresses.isEmpty) return false;
    await _connections.dialOverLan(
      addresses: addresses,
      token: token,
      meeting: meeting,
    );
    return true;
  }

  /// False where the device is not to be reached over the cloud.
  Future<bool> _dialViaCloud(Reconnect meeting) async {
    final cloud = _cloud;
    final deviceId = meeting.deviceId;
    if (cloud == null || !cloud.canReach(deviceId, wakes: meeting.wakes)) {
      return false;
    }
    await _connections.open(meeting, (createLink) async {
      final link = await createLink();
      final offer = await link.offer();
      meeting.reached();
      await link.acceptAnswer(
        await cloud.exchange(deviceId, offer, check: meeting.check),
      );
      return (weOffered: true, address: null);
    });
    return true;
  }
}
