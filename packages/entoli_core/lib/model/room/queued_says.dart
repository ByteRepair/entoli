import "package:collection/collection.dart";

import "../chat_log.dart";
import "../chat_repository.dart";
import "../models.dart";
import "floor.dart";
import "room_log.dart";
import "room_view.dart";
import "steers.dart";

/// What the user said that waits for its turn, as the tray offers it: said
/// into the running turn now, taken back into the composer, or removed. See
/// "Steering a turn" in `packages/entoli_core/lib/model/room/AGENTS.md`.
///
/// A queued say is on the log already, so taking it off the schedule also
/// writes it down as taken back before its turn: never said, as far as the
/// model and the page are concerned.
final class QueuedSays {
  QueuedSays(
    this._view,
    this._log,
    this._repo,
    this._chatId,
    this._floor,
    this._steers, {
    required this._withdrawn,
    required this._newId,
  });

  final RoomView _view;
  final RoomLog _log;
  final ChatRepository _repo;
  final String _chatId;
  final Floor _floor;
  final Steers _steers;

  /// [says] were taken back: nothing answers them.
  final void Function(List<Message> says) _withdrawn;
  final String Function() _newId;

  /// Say the queued say [id] into the running turn it addresses instead,
  /// under an id of its own, since the queued one stays on the log. False
  /// where it is not waiting, or no running turn would read it.
  Future<bool> steer(String id) async {
    final say = _waiting(id);
    if (say == null) return false;
    final copy = say.copyWith(id: _newId(), createdAt: DateTime.now());
    if (!_steers.offer(copy)) return false;
    await _retract(say);
    return true;
  }

  /// Take back the queued say [id] as the composer held it. Null where its
  /// turn has opened.
  Future<Draft?> withdraw(String id) async {
    final say = await _take(id);
    return say == null ? null : draftOf(_repo, _chatId, say);
  }

  /// Remove the queued say [id], files and all.
  Future<void> remove(String id) async {
    final say = await _take(id);
    if (say != null) await dropFiles(_repo, _chatId, say);
  }

  Future<Message?> _take(String id) async {
    final say = _waiting(id);
    if (say == null) return null;
    await _retract(say);
    _withdrawn([say]);
    return say;
  }

  Message? _waiting(String id) =>
      _view.state.queued.firstWhereOrNull((say) => say.id == id);

  /// Off the schedule, and written down as taken back before its turn: shown
  /// taken back before it leaves the queue, so whoever watches sees why it
  /// left, and before it is written, so a turn opening meanwhile follows it.
  /// [say] was found waiting with nothing awaited since, so the schedule
  /// still holds it.
  Future<void> _retract(Message say) async {
    _view.updateMessage(
      say.id,
      (m) => m.copyWith(retraction: Retraction.beforeItsTurn),
    );
    _floor.drop(say.id);
    await _log.append([
      RetractRecord(messageId: say.id, retraction: Retraction.beforeItsTurn),
    ]);
  }
}
