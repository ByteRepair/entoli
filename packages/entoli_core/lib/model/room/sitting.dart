import "dart:async";

/// How the room is stopped before it comes to rest by itself.
enum Stop {
  /// The user's: its turns close `aborted`, and nothing offers to carry them
  /// on.
  abort,

  /// The app going away: the log is left open, so the chat offers Continue.
  /// See "Carrying on an interrupted turn" in
  /// `packages/entoli_core/lib/model/AGENTS.md`.
  interrupt,
}

/// The room's speaking from one stop to the next: what a stop ends whole.
/// Each turn keeps the one it was seated in and a say being written the one
/// it was made in, and asks it before going further, so a stop holds
/// whenever it lands — while a turn closes, while a say is written, after a
/// turn has left the table. See "When a turn is over" in
/// `packages/entoli_core/lib/model/room/AGENTS.md`.
final class Sitting {
  // The future a retry's wait races, beside the value read at once.
  final _stopSignal = Completer<void>();
  Stop? _stopped;

  /// How it was stopped, where it was.
  Stop? get stopped => _stopped;
  bool get isStopped => _stopped != null;

  /// Completes as it is stopped.
  Future<void> get whenStopped => _stopSignal.future;

  /// Once: the room starts another as it stops this one.
  void stop(Stop how) {
    assert(!isStopped, "a sitting is stopped once");
    _stopped = how;
    _stopSignal.complete();
  }
}
