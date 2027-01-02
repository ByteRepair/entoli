import "../chat_repository.dart";
import "../models.dart";
import "room_view.dart";

/// Changes that replace the conversation whole — a thread move or delete, a
/// compaction's marker — so while any is in flight the conversation on screen
/// is about to be replaced.
final class Rewrites {
  Rewrites(this._view, this._repo);

  final RoomView _view;
  final ChatRepository _repo;
  int _inFlight = 0;

  bool get inFlight => _inFlight > 0;

  /// Makes [change] and shows the conversation it leaves; [movesEnd] where
  /// that may end on another reply: what was said of the last end goes.
  Future<void> make(
    Future<Chat> Function(ChatRepository repo) change, {
    bool movesEnd = false,
  }) async {
    _inFlight++;
    final before = {...?_view.chat?.messages.map((m) => m.id)};
    try {
      final now = await change(_repo);
      if (_view.isClosed) return;
      // What landed while the log was read back may be missing from it: a
      // say held behind a compaction is written meanwhile.
      final fresh = [
        ...?_view.chat?.messages.where((m) => !before.contains(m.id)),
      ];
      final read = fresh.isEmpty
          ? const <String>{}
          : now.messages.map((m) => m.id).toSet();
      final landed = [...fresh.where((m) => !read.contains(m.id))];
      _view.show(
        _view.state.copyWith(
          chat: landed.isEmpty
              ? now
              : now.copyWith(messages: [...now.messages, ...landed]),
          clearUnfinishedNotice: movesEnd,
        ),
      );
    } finally {
      _inFlight--;
    }
  }
}
