/// Work done in turn under each key, and at once across them.
class KeyedQueue {
  final _tails = <String, Future<void>>{};

  /// How many keys have work under way or waiting.
  int get length => _tails.length;

  /// Once everything asked for so far is done.
  Future<void> get done => Future.wait([..._tails.values]);

  /// [work] after [key]'s earlier work, however that ended.
  Future<T> run<T>(String key, Future<T> Function() work) {
    final earlier = _tails[key];
    // At once where there is none: a completed future made on a widget test's
    // fake clock waits for a pump.
    final next = earlier == null ? work() : earlier.then((_) => work());
    late final Future<void> tail;
    // Its failure is the caller's, through [next].
    tail = next.then<void>((_) {}, onError: (_) {}).whenComplete(() {
      if (identical(_tails[key], tail)) _tails.remove(key);
    });
    _tails[key] = tail;
    return next;
  }
}
