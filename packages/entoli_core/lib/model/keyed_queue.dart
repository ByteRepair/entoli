/// Work done in turn under each key, and at once across them.
class KeyedQueue {
  final _tails = <String, Future<void>>{};

  int get length => _tails.length;

  Future<void> get done => Future.wait([..._tails.values]);

  /// Waits for everything queued to finish, so a closing hub leaves no write
  /// landing after its files are gone.
  Future<void> settle() async {
    do {
      await done;
    } while (length > 0);
  }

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
