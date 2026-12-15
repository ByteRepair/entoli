import "../chat_repository.dart";
import "../models.dart";
import "loading.dart";
import "room_view.dart";

/// Moving between the conversation's threads. A change appends its record
/// and loads the chat back — which messages another thread leaves live is
/// replay's to answer — so one is refused while another is in flight: a
/// held-down arrow would compute each move from a conversation the previous
/// load is about to replace. See "Threads" in
/// `packages/entoli_core/lib/model/AGENTS.md`.
final class ThreadChanges {
  ThreadChanges(this._view, this._repo, this._loading);

  final RoomView _view;
  final ChatRepository _repo;
  final Loading _loading;
  bool _changing = false;

  /// The conversation a change can be worked out from, or null where none
  /// may be made now.
  Chat? get _changeable => _view.isRunning || _changing ? null : _view.chat;

  /// Read the thread beside the one [messageId] is on. [step] is -1 or 1.
  Future<void> step(String messageId, int step) async {
    await _loading.done;
    final chat = _changeable;
    final to = chat?.threadBeside(messageId, step);
    if (chat == null || to == null) return;
    await change((repo) => repo.selectThread(chat, to));
  }

  /// Delete the thread [messageId] heads, and everything below it.
  Future<void> delete(String messageId) async {
    await _loading.done;
    final chat = _changeable;
    if (chat == null) return;
    await change((repo) => repo.deleteThread(chat, messageId));
  }

  /// Make [change] and show the conversation it leaves.
  Future<void> change(Future<Chat> Function(ChatRepository repo) change) async {
    _changing = true;
    try {
      final now = await change(_repo);
      if (!_view.isClosed) _view.show(_view.state.copyWith(chat: now));
    } finally {
      _changing = false;
    }
  }
}
