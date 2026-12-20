import "package:entoli_core/model/cephalon/desktop_host.dart" show MouseButton;

/// The longest a sleep or wait may pause for.
const maxPause = Duration(seconds: 60);

/// How fast the ghost cursor travels to a point.
enum Speed {
  deliberate(Duration(milliseconds: 600)),
  balanced(Duration(milliseconds: 250)),
  fast(Duration(milliseconds: 80));

  const Speed(this.over);
  final Duration over;
}

/// One line the model wrote, as Cephalon reads it. [id]s rise through a
/// conversation, so a result can be told back by the command it answers.
sealed class CephalonCommand {
  const CephalonCommand(this.id, this.line);

  final int id;

  /// The line as the model wrote it.
  final String line;

  /// Whether it puts anything into the desktop, which the approval mode
  /// gates. A move only moves the ghost cursor.
  bool get touchesDesktop => false;

  @override
  String toString() => "#$id $line";
}

/// A point in picture pixels, or a step from the ghost cursor where
/// [relative].
class PicturePoint {
  const PicturePoint(this.x, this.y, {this.relative = false});
  final double x;
  final double y;
  final bool relative;
}

final class MoveCommand extends CephalonCommand {
  const MoveCommand(
    super.id,
    super.line,
    this.to, {
    this.speed = Speed.balanced,
  });
  final PicturePoint to;
  final Speed speed;
}

final class ClickCommand extends CephalonCommand {
  const ClickCommand(
    super.id,
    super.line, {
    this.button = MouseButton.left,
    this.count = 1,
  });
  final MouseButton button;
  final int count;

  @override
  bool get touchesDesktop => true;
}

/// Held at the ghost cursor, moved to [to] in one timed motion, let go.
final class DragCommand extends CephalonCommand {
  const DragCommand(
    super.id,
    super.line,
    this.to, {
    this.button = MouseButton.left,
  });
  final PicturePoint to;
  final MouseButton button;

  @override
  bool get touchesDesktop => true;
}

final class ScrollCommand extends CephalonCommand {
  const ScrollCommand(super.id, super.line, {required this.dy, this.dx = 0});
  final int dy;
  final int dx;

  @override
  bool get touchesDesktop => true;
}

final class PressCommand extends CephalonCommand {
  const PressCommand(super.id, super.line, this.key);
  final String key;

  @override
  bool get touchesDesktop => true;
}

final class HoldCommand extends CephalonCommand {
  const HoldCommand(super.id, super.line, this.key, {this.button});
  final String key;

  /// The mouse button [key] names, where it names one.
  final MouseButton? button;

  @override
  bool get touchesDesktop => true;
}

/// [command] done with the user's own pointer and keyboard, for an app that
/// ignored it as background input. The user is asked each time.
final class RealCommand extends CephalonCommand {
  const RealCommand(super.id, super.line, this.command);
  final CephalonCommand command;

  @override
  bool get touchesDesktop => true;
}

/// Lets go of every key and button held. Not gated: letting go is always
/// safe.
final class ReleaseCommand extends CephalonCommand {
  const ReleaseCommand(super.id, super.line);
}

final class TextCommand extends CephalonCommand {
  const TextCommand(super.id, super.line, this.text);
  final String text;

  @override
  bool get touchesDesktop => true;
}

final class SleepCommand extends CephalonCommand {
  const SleepCommand(super.id, super.line, this.duration);
  final Duration duration;
}

/// Waits until the monotonic clock of the status block reads [until].
final class WaitCommand extends CephalonCommand {
  const WaitCommand(super.id, super.line, this.until);
  final Duration until;
}

final class SayCommand extends CephalonCommand {
  const SayCommand(super.id, super.line, this.text);
  final String text;
}

final class FinishCommand extends CephalonCommand {
  const FinishCommand(super.id, super.line, this.summary);
  final String summary;
}

/// A line that is not a command, told back to the model as [reason].
final class BadCommand extends CephalonCommand {
  const BadCommand(super.id, super.line, this.reason);
  final String reason;
}

/// A line that names no command, as a model's aside: nothing was attempted,
/// so nothing after it depended on it.
final class NotCommand extends BadCommand {
  const NotCommand(int id, String line) : super(id, line, "not a command");
}
