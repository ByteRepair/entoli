/// The first read of a conversation off disk, as what waits on it sees it.
final class Loading {
  Loading(this.done) {
    done.then((_) => _isDone = true);
  }

  /// Completes once the conversation is read, or could not be.
  final Future<void> done;
  bool _isDone = false;

  /// [done] while the read is under way, and null once it is over: nothing
  /// to await, so what follows runs in the same breath.
  Future<void>? get pending => _isDone ? null : done;
}
