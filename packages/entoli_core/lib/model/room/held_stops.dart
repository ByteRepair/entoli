import "dart:async";

import "round.dart";
import "turn.dart";

/// The stops asked of turns that have not begun, by the say each will
/// answer, as whoever asked for one has them: to look for, and to let go.
abstract interface class HeldStops {
  bool holds(String sayId);

  /// Completes as the next stop is held: a caller waiting on something else
  /// before it asks looks again.
  Future<void> get next;

  /// The stop held for [sayId] is no longer wanted.
  void drop(String sayId);
}

/// Where the room keeps them: held until the turn opens, or dropped.
final class StopHolds implements HeldStops {
  final _stops = <String, Stop>{};
  var _held = Completer<void>();

  /// Stop the turn answering [sayId] as it begins.
  void hold(String sayId, Stop how) {
    _stops[sayId] = how;
    _held.complete();
    _held = Completer<void>();
  }

  @override
  bool holds(String sayId) => _stops.containsKey(sayId);

  @override
  Future<void> get next => _held.future;

  @override
  void drop(String sayId) => _stops.remove(sayId);

  /// The stop held for the say [turn] answers is the turn's, before its
  /// model is asked.
  void apply(Turn turn) {
    if (_stops.remove(turn.answers) case final how?) turn.stop(how);
  }
}
