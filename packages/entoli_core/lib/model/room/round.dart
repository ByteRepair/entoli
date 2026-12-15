/// How a round is stopped before it ends by itself.
enum Stop {
  /// The user's: its turns close `aborted`, and nothing offers to carry them
  /// on.
  abort,

  /// The app going away: the log is left open, so the chat offers Continue.
  /// See "Carrying on an interrupted turn" in
  /// `packages/entoli_core/lib/model/AGENTS.md`.
  interrupt,
}

/// A stretch of the room's speaking that one stop ends: the turns seated in
/// it, and what was said to wait in it. Whatever was begun in a round asks
/// it before going further, so a stop holds whenever it lands — while a
/// turn closes, while a say is written, after a turn has left the table.
final class Round {
  Stop? _stopped;

  /// How it was stopped, where it was.
  Stop? get stopped => _stopped;
  bool get isStopped => _stopped != null;

  /// The first stop is the one that stands.
  void stop(Stop how) => _stopped ??= how;
}
