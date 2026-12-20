import "dart:ui" show Offset;

import "../../model/desktop/desktop_host.dart";
import "drawing.dart";

/// What one command did to the desktop, as the [Desk] that runs it offers:
/// the commands are written against this rather than against a host, so
/// each one says what it means and the desk says how.
abstract interface class DeskHands {
  /// Moves the model's cursor to [to], in picture pixels, at [speed] points
  /// a second. A point on a thumbnail parks it there, the pointer left alone.
  Future<void> move(Offset to, {required double speed});

  /// Where the model's cursor is, in picture pixels.
  Offset get cursor;

  /// A click at the cursor: on a thumbnail, a peek at that display.
  Future<String?> click(DesktopButton button);

  Future<void> hold(DesktopButton button);
  Future<void> scroll(int dy, int dx);
  Future<void> press(String chord);
  Future<void> holdKey(String chord);
  Future<void> releaseAll();
  Future<void> type(String text);

  /// The chord the system shortcut [name] presses, null for none.
  String? hotkey(String name);

  /// Waits [pause], cut short where the user takes over.
  Future<void> pause(Duration pause);

  /// The session's monotonic clock, which the status block reads out.
  Duration get monotonic;

  /// Shows the cursor waiting at [at] for [review], then clicks; the user
  /// cancels with Escape or clicks at once with Tab. Whether it clicked.
  Future<bool> confirm(Offset at, Duration review);

  /// The focused element and what is under the cursor.
  Future<String> inspect();

  /// Turns the model's cursor to point [degrees] from its usual angle.
  Future<void> pointCursor(double degrees);

  /// Draws [mark], its points in picture pixels, over the desktop.
  Future<void> mark(DesktopMark mark);

  Future<void> clearMarks();
}

/// Points a second the cursor moves at, by name.
enum Speed {
  deliberate(800),
  balanced(2000),
  fast(6000);

  const Speed(this.pointsPerSecond);
  final double pointsPerSecond;
}

/// The longest a sleep or wait may pause for.
const maxPause = Duration(seconds: 60);

/// One line the model wrote, as a command. [id]s rise through a session, so
/// a result names the command it is about.
sealed class DeskCommand {
  const DeskCommand(this.id, this.line);

  final int id;

  /// As the model wrote it.
  final String line;

  /// Whether it acts on what is on the screen, which the safety check judges
  /// before it runs.
  bool get acts => false;

  /// Runs it. What is worth telling the model beyond that it ran, or null.
  Future<String?> run(DeskHands hands);

  /// Whether the commands after it in its reply are left: the model said it
  /// is done.
  bool get ends => false;

  @override
  String toString() => "#$id $line";
}

/// To [x],[y] in picture pixels; a signed coordinate is a step from the
/// cursor, no pixel being negative.
final class MoveCommand extends DeskCommand {
  const MoveCommand(
    super.id,
    super.line,
    this.x,
    this.y,
    this.speed, {
    this.relativeX = false,
    this.relativeY = false,
  });

  final double x;
  final double y;
  final double speed;
  final bool relativeX;
  final bool relativeY;

  Offset from(Offset cursor) =>
      Offset(relativeX ? cursor.dx + x : x, relativeY ? cursor.dy + y : y);

  @override
  Future<String?> run(DeskHands hands) async {
    await hands.move(from(hands.cursor), speed: speed);
    return null;
  }
}

final class ClickCommand extends DeskCommand {
  const ClickCommand(super.id, super.line, this.button);

  final DesktopButton button;

  @override
  bool get acts => true;

  @override
  Future<String?> run(DeskHands hands) => hands.click(button);
}

/// Presses [button] and holds it: the moves that follow drag, until release.
final class DragCommand extends DeskCommand {
  const DragCommand(super.id, super.line, this.button);

  final DesktopButton button;

  @override
  bool get acts => true;

  @override
  Future<String?> run(DeskHands hands) async {
    await hands.hold(button);
    return null;
  }
}

final class ScrollCommand extends DeskCommand {
  const ScrollCommand(super.id, super.line, this.dy, this.dx);

  final int dy;
  final int dx;

  @override
  Future<String?> run(DeskHands hands) async {
    await hands.scroll(dy, dx);
    return null;
  }
}

final class PressCommand extends DeskCommand {
  const PressCommand(super.id, super.line, this.chord);

  final String chord;

  @override
  bool get acts => true;

  @override
  Future<String?> run(DeskHands hands) async {
    await hands.press(chord);
    return null;
  }
}

/// Holds a key, or a mouse button, until release.
final class HoldCommand extends DeskCommand {
  const HoldCommand(super.id, super.line, this.chord);

  final String chord;

  DesktopButton? get button => DesktopButton.values.asNameMap()[chord];

  @override
  bool get acts => true;

  @override
  Future<String?> run(DeskHands hands) async {
    final button = this.button;
    await (button == null ? hands.holdKey(chord) : hands.hold(button));
    return null;
  }
}

final class ReleaseCommand extends DeskCommand {
  const ReleaseCommand(super.id, super.line);

  @override
  Future<String?> run(DeskHands hands) async {
    await hands.releaseAll();
    return null;
  }
}

final class HotkeyCommand extends DeskCommand {
  const HotkeyCommand(super.id, super.line, this.name);

  final String name;

  @override
  bool get acts => true;

  @override
  Future<String?> run(DeskHands hands) async {
    final chord = hands.hotkey(name);
    if (chord == null) throw DesktopFailure("no hotkey named $name");
    await hands.press(chord);
    return null;
  }
}

final class TextCommand extends DeskCommand {
  const TextCommand(super.id, super.line, this.text);

  final String text;

  @override
  bool get acts => true;

  @override
  Future<String?> run(DeskHands hands) async {
    await hands.type(text);
    return null;
  }
}

/// Pauses [pause]; with none, the model is done for now and waits for the
/// user.
final class SleepCommand extends DeskCommand {
  const SleepCommand(super.id, super.line, this.pause);

  final Duration? pause;

  @override
  bool get ends => pause == null;

  @override
  Future<String?> run(DeskHands hands) async {
    if (pause case final pause?) await hands.pause(pause);
    return null;
  }
}

/// Waits until the monotonic clock reads [until].
final class WaitCommand extends DeskCommand {
  const WaitCommand(super.id, super.line, this.until);

  final Duration until;

  @override
  Future<String?> run(DeskHands hands) async {
    final left = until - hands.monotonic;
    if (left > maxPause) {
      throw DesktopFailure("at most ${maxPause.inSeconds} seconds ahead");
    }
    if (left > Duration.zero) await hands.pause(left);
    return null;
  }
}

/// A click at [x],[y] after a pause the user can cancel it in.
final class ConfirmCommand extends DeskCommand {
  const ConfirmCommand(super.id, super.line, this.review, this.x, this.y);

  final Duration review;
  final double x;
  final double y;

  @override
  bool get acts => true;

  @override
  Future<String?> run(DeskHands hands) async =>
      await hands.confirm(Offset(x, y), review) ? null : "cancelled";
}

final class InspectCommand extends DeskCommand {
  const InspectCommand(super.id, super.line);

  @override
  Future<String?> run(DeskHands hands) => hands.inspect();
}

/// The task is done; [summary] says what came of it.
final class FinishCommand extends DeskCommand {
  const FinishCommand(super.id, super.line, this.summary);

  final String summary;

  @override
  bool get ends => true;

  @override
  Future<String?> run(DeskHands hands) async => null;
}

/// Stops acting: the rest of the reply is left and every hold let go.
final class StopCommand extends DeskCommand {
  const StopCommand(super.id, super.line);

  @override
  bool get ends => true;

  @override
  Future<String?> run(DeskHands hands) async {
    await hands.releaseAll();
    return null;
  }
}

/// Ends the session: the user said goodbye.
final class HangUpCommand extends DeskCommand {
  const HangUpCommand(super.id, super.line);

  @override
  bool get ends => true;

  @override
  Future<String?> run(DeskHands hands) async {
    await hands.releaseAll();
    return null;
  }
}

/// Turns the cursor to point [degrees] from its usual angle.
final class AngleCommand extends DeskCommand {
  const AngleCommand(super.id, super.line, this.degrees);

  final double degrees;

  @override
  Future<String?> run(DeskHands hands) async {
    await hands.pointCursor(degrees);
    return null;
  }
}

/// Cancels a pending confirm. A reply holding one is not queued behind the
/// reply the confirm is in, or it could never reach it.
final class CancelConfirmCommand extends DeskCommand {
  const CancelConfirmCommand(super.id, super.line);

  @override
  Future<String?> run(DeskHands hands) async => null;
}

/// Draws over the desktop for the user to see: a shape, text, or a dimmed
/// background.
final class MarkCommand extends DeskCommand {
  const MarkCommand(super.id, super.line, this.mark);

  final DesktopMark mark;

  @override
  Future<String?> run(DeskHands hands) async {
    await hands.mark(mark);
    return null;
  }
}

final class ClearMarksCommand extends DeskCommand {
  const ClearMarksCommand(super.id, super.line);

  @override
  Future<String?> run(DeskHands hands) async {
    await hands.clearMarks();
    return null;
  }
}

/// A line that is no command, told back to the model as [reason].
final class BadCommand extends DeskCommand {
  const BadCommand(super.id, super.line, this.reason);

  final String reason;

  @override
  Future<String?> run(DeskHands hands) async => throw DesktopFailure(reason);
}

final _number = r"([+-]?\d+(?:\.\d+)?)";
final _point = RegExp("^\\s*$_number\\s*,\\s*$_number(?:\\s+(\\S+))?\\s*\$");

/// Reads commands out of what the model wrote, one a line, in both of the
/// grammar's forms: `move 10,20 fast` and `move10,20`.
class CommandParser {
  var _nextId = 1;

  List<DeskCommand> parse(String text) => [
    for (final line in text.split("\n")) ?_line(line),
  ];

  DeskCommand? _line(String raw) {
    raw = raw.replaceAll("\r", "").trimLeft();
    final line = raw.trimRight();
    if (line.isEmpty || line.startsWith("```")) return null;
    final id = _nextId++;
    final verb = RegExp(r"^[a-zA-Z]+").firstMatch(line)?.group(0) ?? "";
    final rest = line.substring(verb.length);
    DeskCommand bad(String reason) => BadCommand(id, line, reason);
    switch (verb.toLowerCase()) {
      case "move":
        final point = _point.firstMatch(rest);
        if (point == null) return bad("move takes X,Y and a speed");
        final speedWord = point.group(3);
        final speed = speedWord == null
            ? Speed.balanced.pointsPerSecond
            : Speed.values.asNameMap()[speedWord]?.pointsPerSecond ??
                  double.tryParse(speedWord);
        if (speed == null || speed < 1) {
          return bad(
            "the speed is deliberate, balanced, fast or points a "
            "second",
          );
        }
        bool signed(String n) => n.startsWith("+") || n.startsWith("-");
        return MoveCommand(
          id,
          line,
          double.parse(point.group(1)!),
          double.parse(point.group(2)!),
          speed,
          relativeX: signed(point.group(1)!),
          relativeY: signed(point.group(2)!),
        );
      case "click" || "drag":
        final word = rest.trim().toLowerCase();
        final button = word.isEmpty
            ? DesktopButton.left
            : DesktopButton.values.asNameMap()[word];
        if (button == null) return bad("$verb takes left, right or middle");
        return verb.toLowerCase() == "click"
            ? ClickCommand(id, line, button)
            : DragCommand(id, line, button);
      case "scroll":
        final amounts = RegExp(
          r"^\s*([+-]?\d+)(?:\s*,\s*([+-]?\d+))?\s*$",
        ).firstMatch(rest);
        if (amounts == null) return bad("scroll takes DY or DY,DX");
        return ScrollCommand(
          id,
          line,
          int.parse(amounts.group(1)!),
          int.parse(amounts.group(2) ?? "0"),
        );
      case "press" || "hold":
        final key = rest.trim();
        if (key.isEmpty || key.contains(" ")) {
          return bad("$verb takes one key, such as cmd+c");
        }
        return verb.toLowerCase() == "press"
            ? PressCommand(id, line, key.toLowerCase())
            : HoldCommand(id, line, key.toLowerCase());
      case "release":
        return rest.trim().isEmpty
            ? ReleaseCommand(id, line)
            : bad("release takes nothing");
      case "hotkey":
        final name = rest.trim();
        return name.isEmpty
            ? bad("hotkey takes a name")
            : HotkeyCommand(id, line, name);
      case "text":
        // Everything after the one space is typed as it is, trailing
        // spaces too.
        final text = raw.substring(verb.length);
        final typed = text.startsWith(" ") ? text.substring(1) : text;
        return typed.isEmpty
            ? bad("text takes the characters to type")
            : TextCommand(id, line, typed);
      case "sleep":
        final words = rest.trim();
        if (words.isEmpty) return SleepCommand(id, line, null);
        final ms = int.tryParse(words);
        if (ms == null || ms < 0) return bad("sleep takes milliseconds");
        if (ms > maxPause.inMilliseconds) {
          return bad("sleep is at most ${maxPause.inMilliseconds} ms");
        }
        return SleepCommand(id, line, Duration(milliseconds: ms));
      case "wait":
        final seconds = double.tryParse(rest.trim());
        if (seconds == null || !(seconds >= 0 && seconds < 1e9)) {
          return bad("wait takes the monotonic time to wait until");
        }
        return WaitCommand(
          id,
          line,
          Duration(microseconds: (seconds * 1e6).round()),
        );
      case "confirm" when rest.trim() == ".cancel":
        return CancelConfirmCommand(id, line);
      case "confirm":
        final parts = RegExp(
          r"^\s*(\d+)\s+(\d+(?:\.\d+)?)\s*,\s*(\d+(?:\.\d+)?)\s*$",
        ).firstMatch(rest);
        final ms = int.tryParse(parts?.group(1) ?? "");
        if (parts == null ||
            ms == null ||
            ms < 1 ||
            ms > maxPause.inMilliseconds) {
          return bad("confirm takes milliseconds and X,Y");
        }
        return ConfirmCommand(
          id,
          line,
          Duration(milliseconds: ms),
          double.parse(parts.group(2)!),
          double.parse(parts.group(3)!),
        );
      case "inspect":
        return InspectCommand(id, line);
      case "angle":
        final degrees = double.tryParse(rest.trim());
        if (degrees == null || degrees.abs() > 360) {
          return bad("angle takes degrees from -360 to 360");
        }
        return AngleCommand(id, line, degrees);
      case "cancelconfirmation":
        return CancelConfirmCommand(id, line);
      case "clearannotations":
        return ClearMarksCommand(id, line);
      case "annotations" when rest.trim() == ".clear":
        return ClearMarksCommand(id, line);
      case "rect" || "box" || "fill" || "line" || "circle" || "arc":
      case "polyline" || "platter" || "label" || "bg":
        final mark = MarkSyntax.read(verb.toLowerCase(), rest);
        return mark == null
            ? bad("$verb is not written as the command list has it")
            : MarkCommand(id, line, mark);
      case "finish":
        return FinishCommand(id, line, rest.trim());
      case "stop":
        return StopCommand(id, line);
      case "hangup":
        return HangUpCommand(id, line);
    }
    return bad("not a command");
  }
}
