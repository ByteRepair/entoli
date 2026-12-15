import "../agent_backend.dart" show ConversationRef;
import "../chat_log.dart";
import "../chat_repository.dart";
import "../log.dart";

/// The conversation's log as the room writes it: every writer's records
/// funnel through one queue, so two turns appending to the same file cannot
/// interleave lines. One turn serialises through its own recorder already;
/// the funnel is for the room with more than one, and for what is written
/// between turns.
final class RoomLog {
  RoomLog(this._repo, this._conversation);

  final ChatRepository _repo;
  final ConversationRef _conversation;

  /// Starts null rather than completed: a `Future.value()` built on a widget
  /// test's fake clock completes only when the tree is pumped.
  Future<void>? _queue;

  /// Appends [records] behind every append before it.
  Future<void> append(List<ChatRecord> records) {
    final queued = _queue;
    return _queue =
        (queued == null
                ? Future<void>.sync(
                    () => _repo.appendTo(_conversation, records),
                  )
                : queued.then((_) => _repo.appendTo(_conversation, records)))
            .catchError((Object e) {
              // A failed line must not wedge the queue.
              logFailure("chat", "could not append to $_conversation", e);
            });
  }
}
