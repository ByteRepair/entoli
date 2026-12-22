import "../models.dart";
import "turn.dart";

/// A `/skill` the room runs as code rather than sending as words, one per
/// `WiredSkill`. See "Callbacks, and the wired skill" in
/// `packages/entoli_core/lib/model/AGENTS.md`.
abstract interface class RoomCommand {
  /// The user sent the command with [arguments] after its name; checked ahead
  /// of the room's own rules, so it never steers a turn.
  Future<void> sent(String arguments);

  /// A turn opened on the command: [prompt] is on the log and [turn] has the
  /// floor. True where the command runs the turn itself.
  bool opened(Turn turn, Message prompt, String arguments);
}
