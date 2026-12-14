import "dart:async";

/// A fixed number of places, handed out in the order they were asked for. A
/// freed place passes straight to the first waiter, so a fresh ask cannot
/// take it before the waiter wakes. Each wait has a key it can be taken away
/// by.
class FifoLimit<K extends Object> {
  FifoLimit(this.size, {this.changed});

  final int size;

  /// [key] began or ended a wait.
  final void Function(K key)? changed;

  var _taken = 0;
  final _waiting = <K, Completer<void>>{};

  /// Who waits now, in the order they asked.
  Iterable<K> get waiting => _waiting.keys;

  /// A place, once one is free; [release] gives it back. Throws
  /// [WaitDropped] where [drop] or [close] took the wait away.
  Future<void> acquire(K key) async {
    if (_taken < size) {
      _taken++;
      return;
    }
    assert(!_waiting.containsKey(key), "$key already waits");
    final turn = _waiting[key] = Completer<void>();
    changed?.call(key);
    // The releaser's place is handed over, count and all.
    await turn.future;
  }

  void release() {
    if (_waiting.isNotEmpty) {
      final next = _waiting.keys.first;
      _waiting.remove(next)!.complete();
      changed?.call(next);
    } else if (_taken > 0) {
      _taken--;
    }
  }

  /// [run] in a place, given back when it is done.
  Future<T> hold<T>(K key, Future<T> Function() run) async {
    await acquire(key);
    try {
      return await run();
    } finally {
      release();
    }
  }

  /// [key]'s wait ends without a place; false where it was not waiting.
  bool drop(K key) {
    final turn = _waiting.remove(key);
    if (turn == null) return false;
    turn.completeError(const WaitDropped());
    changed?.call(key);
    return true;
  }

  /// Every wait [test] picks ends without a place; false where none did.
  bool dropWhere(bool Function(K key) test) =>
      [..._waiting.keys.where(test)].map(drop).fold(false, (a, b) => a || b);

  /// Every wait ends without a place.
  void close() => dropWhere((_) => true);
}

/// A wait for a place, taken away before it got one.
class WaitDropped implements Exception {
  const WaitDropped();
}
