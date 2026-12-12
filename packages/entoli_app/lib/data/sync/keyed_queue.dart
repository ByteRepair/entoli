/// Work done in turn under each key, and at once across them.
class KeyedQueue {
  final _tails = <String, Future<void>>{};

  /// Once everything asked for so far is done.
  Future<void> get done => Future.wait([..._tails.values]);

  /// [work] after [key]'s earlier work, however that ended.
  Future<void> run(String key, Future<void> Function() work) {
    final next = (_tails[key] ?? Future.value()).then((_) => work());
    late final Future<void> tail;
    // Its failure is the caller's, through [next].
    tail = next.catchError((_) {}).whenComplete(() {
      if (identical(_tails[key], tail)) _tails.remove(key);
    });
    _tails[key] = tail;
    return next;
  }
}
