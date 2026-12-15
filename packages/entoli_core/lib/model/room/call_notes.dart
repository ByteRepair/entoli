import "../caption.dart";
import "../chat_log.dart";
import "../chat_repository.dart";
import "../log.dart";
import "../models.dart";
import "loading.dart";
import "room_log.dart";
import "room_view.dart";

/// What is kept about a call after its turn: an event that happened to it
/// — a job's end, the replies suggested under an answer — and where the user
/// moved its card. A caption of a live conversation is kept the same way.
final class CallNotes {
  CallNotes(this._view, this._log, this._repo, this._chatId, this._loading);

  final RoomView _view;
  final RoomLog _log;
  final ChatRepository _repo;
  final String _chatId;
  final Loading _loading;

  /// Keep an event of [kind] about the call [id]: on the log through the
  /// room's queue, and on the chat on screen. Done once the log has it.
  Future<void> event(String id, String kind, Map<String, dynamic> data) =>
      _keep(
        id,
        kind,
        data,
        (chat) => chat.copyWith(
          callEvents: withCallEvent(chat.callEvents, id, kind, data),
        ),
      );

  Future<void> caption(Caption caption) => _keep(
    caption.id,
    Caption.eventKind,
    caption.toJson(),
    (chat) => chat.copyWith(captions: chat.captions.having(caption)),
  );

  Future<void> _keep(
    String id,
    String kind,
    Map<String, dynamic> data,
    Chat Function(Chat chat) shown,
  ) async {
    final written = _log.append([
      ChatRecord.callEvent(callId: id, kind: kind, data: data),
    ]);
    // After the load, which may have read the log before this line landed.
    if (_loading.pending case final loading?) await loading;
    if (!_view.isClosed) _view.updateChat(shown);
    await written;
  }

  /// Moves the dynamic card on call [callId]'s result to [to], or back to
  /// the data it was shown with where [to] is null, in `sm.json`. The agent
  /// is not told.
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
