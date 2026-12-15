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

/// The room's speaking from one end to the next: what a stop or a failure
/// ends whole. Each turn keeps the one it was seated in and a say being
/// written the one it was made in, and asks it before going further, so an
/// end holds whenever it lands — while a turn closes, while a say is
/// written, after a turn has left the table. See "When a turn is over" in
/// `packages/entoli_core/lib/model/room/AGENTS.md`.
final class Sitting {
  // The future a retry's wait races, beside the value read at once.
  final _stopSignal = Completer<void>();
  Stop? _stopped;
  bool _failed = false;

  /// How it was stopped, where it was.
  Stop? get stopped => _stopped;
  bool get isStopped => _stopped != null;

  /// Stopped or failed: nothing of it goes on.
  bool get isOver => isStopped || _failed;

  /// Completes as it is stopped.
  Future<void> get whenStopped => _stopSignal.future;

  /// The first stop is the one that stands.
  void stop(Stop how) {
    if (isStopped) return;
    _stopped = how;
    _stopSignal.complete();
  }

  /// One of its turns failed. Its other turns run on, and can still be
  /// stopped.
  void fail() => _failed = true;
}
