import "../models.dart";
import "loading.dart";
import "rewrites.dart";
import "room_view.dart";

/// Moving between the conversation's threads. Which messages another thread
/// leaves live is replay's to answer, so a change is a [Rewrites] one, and
/// is refused while any is in flight: a held-down arrow would compute each
/// move from a conversation about to be replaced. See "Threads" in
/// `packages/entoli_core/lib/model/conversation-log.md`.
final class ThreadChanges {
  ThreadChanges(this._view, this._rewrites, this._loading);

  final RoomView _view;
  final Rewrites _rewrites;
  final Loading _loading;

  /// The conversation a change can be worked out from, or null where none
  /// may be made now. Not during a compaction: its marker is worked out from
  /// the thread as it stood, and a paired device's tap can arrive meanwhile.
  Chat? get _changeable =>
      _view.isRunning || _view.state.compacting || _rewrites.inFlight
      ? null
      : _view.chat;

  /// Read the thread beside the one [messageId] is on. [step] is -1 or 1.
  Future<void> step(String messageId, int step) async {
    await _loading.done;
    final chat = _changeable;
    final to = chat?.threadBeside(messageId, step);
    if (chat == null || to == null) return;
    await _rewrites.make((repo) => repo.selectThread(chat, to), movesEnd: true);
  }

  /// Delete the thread [messageId] heads, and everything below it.
  Future<void> delete(String messageId) async {
    await _loading.done;
    final chat = _changeable;
    if (chat == null) return;
    await _rewrites.make(
      (repo) => repo.deleteThread(chat, messageId),
      movesEnd: true,
    );
  }
}
