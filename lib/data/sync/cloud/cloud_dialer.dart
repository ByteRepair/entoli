import "dart:async";

import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/sync/cloud_board.dart";
import "package:uuid/uuid.dart";

import "../signaling/lan_signaler.dart" show SignalingException;
import "cloud_signal.dart";

/// Swaps the SDP of a connection with another device over the board: an
/// offer left for it, and the answer it leaves back.
class CloudDialer {
  CloudDialer({
    required this._board,
    required this._selfId,
    required this._onOffer,
    this._poll = const Duration(seconds: 5),
  });

  final CloudBoard _board;
  final String _selfId;

  /// Another device is dialling. Completes once it is connected, or not.
  final Future<void> Function(CloudOffer offer) _onOffer;

  /// How often an answer is looked for, where no push says it has come.
  final Duration _poll;

  /// How long a device that left a dial unanswered is not dialled again
  /// unasked: every note put up wakes the user's phones.
  static const _rest = Duration(hours: 1);

  /// When each device last left a dial unanswered.
  final _unansweredAt = <String, DateTime>{};

  /// The answers waited on, by the offer's id.
  final _awaited = <String, Completer<String>>{};

  /// The offers already answered: one stays up until its sender sees that.
  final _answered = <String>{};
  final _answering = <Future<void>>{};

  static String _offersTo(String deviceId) => "offer/$deviceId/";

  static String _answersTo(String deviceId) => "answer/$deviceId/";

  /// Completes once every offer being answered has been.
  Future<void> get settled => Future.wait(_answering.toList());

  /// Whether [deviceId] left a dial unanswered not long ago.
  bool isSilent(String deviceId) {
    final at = _unansweredAt[deviceId];
    return at != null && DateTime.now().difference(at) < _rest;
  }

  void forgetSilences() => _unansweredAt.clear();

  /// Leaves [deviceId] the offer [sdp], and completes with its answer.
  /// [check] throws where the dial is called off.
  Future<String> exchange(
    String deviceId,
    String sdp, {
    required void Function() check,
  }) async {
    final offer = CloudSignal(id: const Uuid().v4(), sdp: sdp);
    final offerNote = "${_offersTo(deviceId)}$_selfId";
    final answer = _awaited[offer.id] = Completer<String>();
    final poll = Timer.periodic(_poll, (_) {
      try {
        check();
        unawaited(_look());
      } catch (error) {
        if (!answer.isCompleted) answer.completeError(error);
      }
    });
    try {
      return await _board
          .post(offerNote, offer.encode())
          .then((_) => answer.future)
          .timeout(
            CloudSignal.life,
            onTimeout: () {
              _unansweredAt[deviceId] = DateTime.now();
              throw const SignalingException("the other device did not answer");
            },
          );
    } finally {
      poll.cancel();
      _awaited.remove(offer.id);
      answer.future.ignore();
      unawaited(_clear([offerNote, "${_answersTo(_selfId)}$deviceId"]));
    }
  }

  Future<void> _look() async {
    try {
      hear(await _board.read());
    } catch (error) {
      logFailure("sync", "looking for an answer in iCloud", error);
    }
  }

  /// Takes in what is left for this device among [notes].
  void hear(Map<String, String> notes) {
    final offers = _offersTo(_selfId);
    final answers = _answersTo(_selfId);
    for (final MapEntry(key: note, value: text) in notes.entries) {
      if (note.startsWith(offers)) {
        _hearOffer(note, note.substring(offers.length), text);
      } else if (note.startsWith(answers)) {
        final signal = CloudSignal.decode(text);
        _awaited.remove(signal?.id)?.complete(signal!.sdp);
      }
    }
  }

  void _hearOffer(String note, String deviceId, String text) {
    final signal = CloudSignal.decode(text);
    if (signal == null || signal.isStale) {
      // Its sender did not live to clear it up.
      unawaited(_clear([note]));
    } else if (_answered.add(signal.id)) {
      _unansweredAt.remove(deviceId);
      final answering = _answer(deviceId, signal);
      _answering.add(answering);
      unawaited(answering.whenComplete(() => _answering.remove(answering)));
    }
  }

  Future<void> _answer(String deviceId, CloudSignal offer) async {
    try {
      await _onOffer(
        CloudOffer(
          deviceId: deviceId,
          sdp: offer.sdp,
          reply: (sdp) => _board.post(
            "${_answersTo(deviceId)}$_selfId",
            CloudSignal(id: offer.id, sdp: sdp).encode(),
          ),
        ),
      );
    } catch (error) {
      logFailure("sync", "answering an offer in iCloud failed", error);
    }
  }

  Future<void> _clear(List<String> notes) async {
    try {
      await _board.takeDown(notes);
    } catch (error) {
      logFailure("sync", "clearing up in iCloud", error);
    }
  }
}
