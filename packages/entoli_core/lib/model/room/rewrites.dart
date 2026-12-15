import "../chat_repository.dart";
import "../models.dart";
import "room_view.dart";

/// Changes that replace the conversation whole: a move between threads, a
/// thread deleted, a compaction's marker. Each appends its record and loads
/// the chat back, so while any is in flight the conversation on screen is
/// about to be replaced. A thread change is worked out from it, so it
/// asks [inFlight] first.
final class Rewrites {
  Rewrites(this._view, this._repo);

  final RoomView _view;
  final ChatRepository _repo;
  int _inFlight = 0;

  bool get inFlight => _inFlight > 0;

  /// Make [change] and show the conversation it leaves. [movesEnd] where
  /// that may end on another reply: what was said of the last end goes.
  Future<void> make(
    Future<Chat> Function(ChatRepository repo) change, {
    bool movesEnd = false,
  }) async {
    _inFlight++;
    try {
      final now = await change(_repo);
      if (_view.isClosed) return;
      _view.show(
        _view.state.copyWith(chat: now, clearUnfinishedNotice: movesEnd),
      );
    } finally {
      _inFlight--;
    }
  }
}
