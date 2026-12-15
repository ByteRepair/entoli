import "dart:async";

import "turn.dart";

/// The stops asked of turns that have not begun, by the say each will
/// answer: held until the turn opens, or dropped.
final class HeldStops {
  final _stops = <String, Stop>{};
  var _held = Completer<void>();

  /// Stop the turn answering [sayId] as it begins.
  void hold(String sayId, Stop how) {
    _stops[sayId] = how;
    _held.complete();
    _held = Completer<void>();
  }

  bool holds(String sayId) => _stops.containsKey(sayId);

  /// Completes as the next stop is held: a caller waiting on something else
  /// before it asks looks again.
  Future<void> get next => _held.future;

  /// The stop held for [sayId] is no longer wanted.
  void drop(String sayId) => _stops.remove(sayId);

  /// The stop held for the say [turn] answers is the turn's, before its
  /// model is asked.
  void apply(Turn turn) {
    if (_stops.remove(turn.answers) case final how?) turn.stop(how);
  }
}
