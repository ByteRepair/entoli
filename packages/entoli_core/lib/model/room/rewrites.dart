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

  /// Make [change] and show the conversation it leaves.
  Future<void> make(Future<Chat> Function(ChatRepository repo) change) async {
    _inFlight++;
    try {
      final now = await change(_repo);
      if (!_view.isClosed) _view.show(_view.state.copyWith(chat: now));
    } finally {
      _inFlight--;
    }
  }
}
