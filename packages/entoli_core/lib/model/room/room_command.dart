import "../models.dart";
import "turn.dart";

/// A `/skill` the room runs as code rather than sending as words: one per
/// `WiredSkill`. Both moments a command has are here, so adding one is a
/// class and its line in the room's lookup. See "Callbacks, and the wired
/// skill" in `packages/entoli_core/lib/model/AGENTS.md`.
abstract interface class RoomCommand {
  /// The user sent the command, with [arguments] after its name. Checked
  /// ahead of the room's own rules for a say, the way the `!` bypass is: a
  /// command the user sends never steers a turn.
  Future<void> sent(String arguments);

  /// A turn opened on the command: [prompt] is on the log and [turn] has the
  /// floor. True where the command runs the turn itself, false where a
  /// participant answers it like anything said.
  bool opened(Turn turn, Message prompt, String arguments);
}
