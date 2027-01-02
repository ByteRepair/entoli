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
  /// [keepsLanded] where the floor is held meanwhile, so what lands goes on
  /// the end of the log as of the screen, and is kept if the read missed it.
  Future<void> make(
    Future<Chat> Function(ChatRepository repo) change, {
    bool movesEnd = false,
    bool keepsLanded = false,
  }) async {
    _inFlight++;
    final before = _view.chat?.messages.length ?? 0;
    try {
      final now = await change(_repo);
      if (_view.isClosed) return;
      final fresh = keepsLanded
          ? [...?_view.chat?.messages.skip(before)]
          : const <Message>[];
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
