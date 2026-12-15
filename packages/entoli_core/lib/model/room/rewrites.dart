import "../chat_repository.dart";
import "../models.dart";
import "room_view.dart";

/// Changes that replace the conversation whole — a move between threads, a
/// thread deleted, a compaction's marker — one at a time: each is worked out
/// from the conversation on screen, which the one in flight is about to
/// replace.
final class Rewrites {
  Rewrites(this._view, this._repo);

  final RoomView _view;
  final ChatRepository _repo;
  bool _inFlight = false;

  /// Whether one is in flight, so nothing may be worked out from the
  /// conversation as it stands.
  bool get inFlight => _inFlight;

  /// Make [change] and show the conversation it leaves.
  Future<void> make(Future<Chat> Function(ChatRepository repo) change) async {
    _inFlight = true;
    try {
      final now = await change(_repo);
      if (!_view.isClosed) _view.show(_view.state.copyWith(chat: now));
    } finally {
      _inFlight = false;
    }
  }
}
