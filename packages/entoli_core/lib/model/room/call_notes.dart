import "../chat_log.dart";
import "../chat_repository.dart";
import "../log.dart";
import "../models.dart";
import "loading.dart";
import "room_log.dart";
import "room_view.dart";

/// What is kept about a call after its turn: events and where the user moved
/// its card.
final class CallNotes {
  CallNotes(this._view, this._log, this._repo, this._chatId, this._loading);

  final RoomView _view;
  final RoomLog _log;
  final ChatRepository _repo;
  final String _chatId;
  final Loading _loading;

  /// Keeps an event of [kind] about call [id] on the log and on screen, done
  /// once the log has it.
  Future<void> event(String id, String kind, Map<String, dynamic> data) async {
    final written = _log.append([
      ChatRecord.callEvent(callId: id, kind: kind, data: data),
    ]);
    // After the load, which may have read the log before this line landed.
    if (_loading.pending case final loading?) await loading;
    if (!_view.isClosed) {
      _view.updateChat(
        (chat) => chat.copyWith(
          callEvents: withCallEvent(chat.callEvents, id, kind, data),
        ),
      );
    }
    await written;
  }

  /// Moves the dynamic card on call [callId]'s result to [to] in `sm.json`, or
  /// back where [to] is null; the agent is not told.
  Future<void> moveCard(String callId, Map<String, dynamic>? to) async {
    await _loading.done;
    if (_view.isClosed || _view.chat == null) return;
    final next = await _repo.cards.move(_chatId, callId, to);
    if (next == null) {
      logFailure(
        "cards",
        "$callId's state would put sm.json over "
            "${CardStates.maxBytes ~/ 1024} KB",
      );
      return;
    }
    if (!_view.isClosed) _view.updateChat((c) => c.copyWith(cardStates: next));
  }
}
