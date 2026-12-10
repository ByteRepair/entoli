import "dart:async";

import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/sync/cloud_board.dart";
import "package:entoli_core/model/sync/devices.dart";
import "package:entoli_core/model/sync/identity.dart";
import "package:uuid/uuid.dart";

import "../signaling/lan_signaler.dart" show SignalingException;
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
    required this._sleeps,
    required this._onPaired,
    required this._onOffer,
    this._poll = const Duration(seconds: 3),
  });

  /// A card older than this is a device that is gone, or an install that is.
  static const _cardLife = Duration(days: 30);

  final CloudBoard _board;
  final SyncIdentity _identity;
  final DeviceRegistry _registry;
  final bool Function() _enabled;
  final String Function() _deviceName;

  /// Whether this device sleeps, so that reaching it means waking it.
  final bool _sleeps;

  /// A device was paired with.
  final Future<void> Function() _onPaired;

  /// A paired device is dialling. Completes once it is connected, or not.
  final Future<void> Function(CloudOffer offer) _onOffer;

  /// How often an answer is looked for, where no push says it has come.
  final Duration _poll;

  final _changes = StreamController<void>.broadcast();
  Future<void>? _refreshing;
  bool _again = false;
  bool _listening = false;

  /// Whether this device's card may be up.
  bool _joined = false;

  /// The offers already answered: one stays up until its sender sees that.
  final _answered = <String>{};
  final _answering = <Future<void>>{};

  /// Brings this device and the board up to date with each other: its card
  /// put up, the devices there paired with, and their offers answered.
  /// Switched off, its card is taken down and what it paired with kept.
  Future<void> refresh() {
    _again = true;
    return _refreshing ??= _refreshAll();
  }

  /// The board changed. Completes once any dial found there is answered.
  Future<void> _changed() async {
    await refresh();
    _changes.add(null);
    await Future.wait(_answering.toList());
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
    final notes = await _board.read();
    await _putUpCard(notes);
    await _pairWith(await _cardsIn(notes));
    _answerOffersIn(notes);
  }

  /// Asks nothing of the board where this run put nothing on it, so a user
  /// who switched it off is left alone.
  Future<void> _leave() async {
    if (!_joined) return;
    await _board.takeDown(DeviceCard.noteOf(_identity.id));
    _joined = false;
  }

  Future<void> _putUpCard(Map<String, String> notes) async {
    final note = DeviceCard.noteOf(_identity.id);
    final card = await DeviceCard.write(
      _identity,
      name: _deviceName(),
      sleeps: _sleeps,
      day: DateTime.now(),
    );
    _joined = true;
    if (notes[note] != card) await _board.post(note, card);
  }

  Future<List<DeviceCard>> _cardsIn(Map<String, String> notes) async => [
    for (final MapEntry(key: note, value: text) in notes.entries)
      ?await DeviceCard.read(note, text),
  ];

  Future<void> _pairWith(List<DeviceCard> cards) async {
    final known = {
      _identity.id,
      ...await _registry.unpaired(),
      for (final device in await _registry.list()) device.id,
    };
    final oldest = DateTime.now().subtract(_cardLife);
    var paired = false;
    for (final card in cards) {
      if (known.contains(card.device.id)) continue;
      if (card.postedOn.isBefore(oldest)) continue;
      await _registry.setPairingSecret(
        card.device.id,
        await card.pairingSecret(_identity),
      );
      await _registry.add(card.device);
      paired = true;
    }
    if (paired) await _onPaired();
  }

  // ------------------------------------------------------------- offers

  static String _offersTo(String deviceId) => "offer/$deviceId/";

  static String _offerNote({required String to, required String from}) =>
      "${_offersTo(to)}$from";

  static String _answerNote({required String to, required String from}) =>
      "answer/$to/$from";

  void _answerOffersIn(Map<String, String> notes) {
    final toUs = _offersTo(_identity.id);
    for (final MapEntry(key: note, value: text) in notes.entries) {
      if (!note.startsWith(toUs)) continue;
      final signal = CloudSignal.decode(text);
      if (signal == null || signal.isStale) {
        // Its sender did not live to clear it up.
        unawaited(_clear([note]));
      } else if (_answered.add(signal.id)) {
        final answering = _answer(note.substring(toUs.length), signal);
        _answering.add(answering);
        unawaited(answering.whenComplete(() => _answering.remove(answering)));
      }
    }
  }

  Future<void> _answer(String deviceId, CloudSignal offer) async {
    try {
      await _onOffer(
        CloudOffer(
          deviceId: deviceId,
          sdp: offer.sdp,
          reply: (sdp) => _board.post(
            _answerNote(to: deviceId, from: _identity.id),
            CloudSignal(id: offer.id, sdp: sdp).encode(),
          ),
        ),
      );
    } catch (error) {
      logFailure("sync", "answering an offer in iCloud failed", error);
    }
  }

  /// Leaves [deviceId] the [offer] and waits for its answer. One that sleeps
  /// is left alone unless [wake]. [check] throws where the dial is called off.
  Future<String> exchange(
    String deviceId, {
    required Future<String> Function() offer,
    required bool wake,
    required void Function() check,
  }) async {
    if (!_enabled()) throw const SignalingException("iCloud Sync is off");
    final cards = await _cardsIn(await _board.read());
    final card = cards.where((card) => card.device.id == deviceId).firstOrNull;
    if (card == null) {
      throw const SignalingException("the other device is not on iCloud Sync");
    }
    if (card.sleeps && !wake) {
      throw const SignalingException("the other device may be asleep");
    }
    final sent = CloudSignal(id: const Uuid().v4(), sdp: await offer());
    final offerNote = _offerNote(to: deviceId, from: _identity.id);
    final answerNote = _answerNote(to: _identity.id, from: deviceId);
    try {
      await _board.post(offerNote, sent.encode());
      for (
        final waited = Stopwatch()..start();
        waited.elapsed < CloudSignal.life;
      ) {
        await _changes.stream.first.timeout(_poll, onTimeout: () {});
        check();
        final answer = CloudSignal.decode((await _board.read())[answerNote]);
        if (answer?.id == sent.id) return answer!.sdp;
      }
      throw const SignalingException("the other device did not answer");
    } finally {
      unawaited(_clear([offerNote, answerNote]));
    }
  }

  Future<void> _clear(List<String> notes) async {
    try {
      for (final note in notes) {
        await _board.takeDown(note);
      }
    } catch (error) {
      logFailure("sync", "clearing up in iCloud", error);
    }
  }
}
