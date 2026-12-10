import "dart:async";

import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/sync/cloud_board.dart";
import "package:entoli_core/model/sync/devices.dart";
import "package:entoli_core/model/sync/identity.dart";

import "cloud_dialer.dart";
import "cloud_signal.dart";
import "device_card.dart";

/// The user's own devices meeting through their cloud account: pairing with
/// no code, and reaching each other where no network joins them.
class CloudSync {
  CloudSync({
    required this._board,
    required this._identity,
    required this._registry,
    required this._enabled,
    required this._deviceName,
    required this._onPaired,
    required this._onOffer,
  });

  /// How long a device that left a dial unanswered is not dialled again
  /// unasked: every note put up wakes the user's phones.
  static const _rest = Duration(hours: 1);

  final CloudBoard _board;
  final SyncIdentity _identity;
  final DeviceRegistry _registry;
  final bool Function() _enabled;
  final String Function() _deviceName;

  /// A device was paired with.
  final Future<void> Function() _onPaired;

  /// A paired device is dialling. Completes once it is connected, or not.
  final Future<void> Function(CloudOffer offer) _onOffer;

  late final _dialer = CloudDialer(
    board: _board,
    selfId: _identity.id,
    onOffer: (offer) {
      _unansweredAt.remove(offer.deviceId);
      return _onOffer(offer);
    },
  );

  Future<void>? _refreshing;
  bool _again = false;
  bool _listening = false;

  /// Whether this device's card may be up.
  bool _joined = false;

  /// The board as it was last read.
  Map<String, String> _notes = const {};

  /// When each device last left a dial unanswered.
  final _unansweredAt = <String, DateTime>{};

  /// Brings this device and the board up to date with each other: its card
  /// put up, the devices there paired with, and their offers answered.
  /// Switched off, its card is taken down and what it paired with kept.
  Future<void> refresh() {
    _again = true;
    return _refreshing ??= _refreshAll();
  }

  /// The user came back to the app: [refresh], and whatever was silent
  /// before may have come back too.
  Future<void> reopened() {
    _unansweredAt.clear();
    return refresh();
  }

  /// Whether [device] is this one's to pair with and keep: one that paired
  /// here, while this is switched on.
  bool keeps(PairedDevice device) => device.viaCloud && _enabled();

  /// Whether [deviceId] can be dialled here. One that sleeps, or that was
  /// silent just now, is left alone unless [wake].
  Future<bool> canReach(String deviceId, {required bool wake}) async {
    if (!_enabled()) return false;
    final note = DeviceCard.noteOf(deviceId);
    final card = await DeviceCard.read(note, _notes[note]);
    if (card == null) return false;
    return wake || !(card.sleeps || _isResting(deviceId));
  }

  /// Leaves [deviceId] the offer [sdp], and completes with its answer.
  /// [check] throws where the dial is called off.
  Future<String> exchange(
    String deviceId,
    String sdp, {
    required void Function() check,
  }) async {
    try {
      return await _dialer.exchange(deviceId, sdp, check: check);
    } on NoAnswerException {
      _unansweredAt[deviceId] = DateTime.now();
      rethrow;
    }
  }

  bool _isResting(String deviceId) {
    final at = _unansweredAt[deviceId];
    return at != null && DateTime.now().difference(at) < _rest;
  }

  /// The board changed. Completes once any dial found there is answered.
  Future<void> _changed() async {
    await refresh();
    await _dialer.settled;
  }

  Future<void> _refreshAll() async {
    while (_again) {
      _again = false;
      try {
        await (_enabled() ? _join() : _leave());
      } catch (error) {
        logFailure("sync", "reaching iCloud", error);
      }
    }
    _refreshing = null;
  }

  Future<void> _join() async {
    if (!_listening) {
      await _board.listen(_changed);
      _listening = true;
    }
    final notes = _notes = await _board.read();
    await _putUpCard(notes);
    await _pairWithThoseIn(notes);
    _dialer.hear(notes);
  }

  /// Asks nothing of the board where this run put nothing on it, so a user
  /// who switched it off is left alone.
  Future<void> _leave() async {
    if (!_joined) return;
    await _board.takeDown([DeviceCard.noteOf(_identity.id)]);
    _joined = false;
  }

  Future<void> _putUpCard(Map<String, String> notes) async {
    final note = DeviceCard.noteOf(_identity.id);
    final card = await DeviceCard.write(
      _identity,
      name: _deviceName(),
      sleeps: _board.wakesApp,
      day: DateTime.now(),
    );
    _joined = true;
    if (notes[note] != card) await _board.post(note, card);
  }

  Future<void> _pairWithThoseIn(Map<String, String> notes) async {
    final passedOver = {
      DeviceCard.noteOf(_identity.id),
      for (final id in await _registry.unpaired()) DeviceCard.noteOf(id),
      for (final device in await _registry.list()) DeviceCard.noteOf(device.id),
    };
    var paired = false;
    for (final MapEntry(key: note, value: text) in notes.entries) {
      if (passedOver.contains(note)) continue;
      final card = await DeviceCard.read(note, text);
      if (card == null || card.isStale) continue;
      await _registry.setPairingSecret(
        card.device.id,
        await card.pairingSecret(_identity),
      );
      await _registry.add(card.device);
      paired = true;
    }
    if (paired) await _onPaired();
  }
}
