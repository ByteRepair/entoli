/// Runs [each] for every index below [count], at most [limit] at once: each
/// worker takes the next index as it finishes one.
Future<void> forEachBounded(
  int count,
  int limit,
  Future<void> Function(int index) each,
) async {
  var next = 0;
  Future<void> worker() async {
    while (next < count) {
      await each(next++);
    }
  }

  await Future.wait([for (var w = 0; w < limit && w < count; w++) worker()]);
}
