import "package:entoli_core/model/cephalon/desktop_host.dart" show MouseButton;

import "command.dart";

/// Reads commands out of a reply as it streams in, one per line. A line that
/// is not a command becomes a [BadCommand] rather than an error, so the
/// model is told what was wrong with it.
class CommandParser {
  var _nextId = 1;
  final _pending = StringBuffer();

  /// The commands of the lines [chunk] completes.
  List<CephalonCommand> feed(String chunk) {
    _pending.write(chunk);
    final text = "$_pending";
    final end = text.lastIndexOf("\n");
    if (end < 0) return const [];
    _pending
      ..clear()
      ..write(text.substring(end + 1));
    return [
      for (final line in text.substring(0, end).split("\n")) ?parseLine(line),
    ];
  }

  /// The command of the line still unfinished, where there is one.
  List<CephalonCommand> close() {
    final rest = "$_pending";
    _pending.clear();
    return [?parseLine(rest)];
  }

  /// [line] as a command, or null where it is blank or a code fence.
  CephalonCommand? parseLine(String line) {
    line = line.replaceAll("\r", "").trimLeft();
    if (line.trim().isEmpty || line.startsWith("```")) return null;
    return _parse(_nextId++, line.trimRight(), line);
  }

  /// [body] as command [id], written as [line]: all of it, or what follows
  /// `real`.
  CephalonCommand _parse(int id, String line, String body) {
    final space = body.indexOf(" ");
    final verb = (space < 0 ? body : body.substring(0, space)).toLowerCase();
    // Text keeps its own spacing; the rest of the commands do not care.
    final raw = space < 0 ? "" : body.substring(space + 1);
    final rest = raw.trim();
    final words = rest.isEmpty ? const <String>[] : rest.split(_spaces);
    CephalonCommand bad(String reason) => BadCommand(id, line, reason);

    switch (verb) {
      case "move":
        final point = _point.firstMatch(rest);
        if (point == null) return bad("move takes X,Y, or +DX,-DY");
        final speedWord = point.group(3)?.trim().toLowerCase();
        final speed = speedWord == null || speedWord.isEmpty
            ? Speed.balanced
            : Speed.values.where((s) => s.name == speedWord).firstOrNull;
        if (speed == null) {
          return bad("the speed is deliberate, balanced or fast");
        }
        return MoveCommand(id, line, _pointOf(point), speed: speed);
      case "click":
        var button = MouseButton.left;
        var count = 1;
        for (final word in words) {
          final named = _button(word);
          final number = int.tryParse(word);
          if (named != null) {
            button = named;
          } else if (number != null && number >= 1 && number <= 3) {
            count = number;
          } else {
            return bad("click takes a button and a count from 1 to 3");
          }
        }
        return ClickCommand(id, line, button: button, count: count);
      case "drag":
        final named = words.isEmpty ? null : _button(words.first);
        final at = named == null ? rest : rest.substring(words.first.length);
        final point = _point.firstMatch(at.trim());
        if (point == null || (point.group(3) ?? "").trim().isNotEmpty) {
          return bad("drag takes an optional button and X,Y");
        }
        return DragCommand(
          id,
          line,
          _pointOf(point),
          button: named ?? MouseButton.left,
        );
      case "scroll":
        final amounts = _scroll.firstMatch(rest);
        if (amounts == null) return bad("scroll takes DY, or DY,DX");
        return ScrollCommand(
          id,
          line,
          dy: int.parse(amounts.group(1)!),
          dx: int.parse(amounts.group(2) ?? "0"),
        );
      case "press" || "hold":
        if (words.length != 1) return bad("$verb takes one key, such as cmd+c");
        return verb == "press"
            ? PressCommand(id, line, words.single)
            : HoldCommand(
                id,
                line,
                words.single,
                button: _button(words.single),
              );
      case "real":
        final command = _parse(id, line, raw.trimLeft());
        if (command is BadCommand) return command;
        if (command is RealCommand || !command.touchesDesktop) {
          return bad(
            "real goes before click, drag, scroll, press, hold or text",
          );
        }
        return RealCommand(id, line, command);
      case "release":
        if (words.isNotEmpty) return bad("release takes nothing");
        return ReleaseCommand(id, line);
      case "text":
        if (raw.isEmpty) return bad("text takes the characters to type");
        return TextCommand(id, line, raw);
      case "sleep":
        final ms = words.length == 1 ? int.tryParse(words.single) : null;
        if (ms == null || ms < 0) return bad("sleep takes milliseconds");
        if (ms > maxPause.inMilliseconds) {
          return bad("sleep is at most ${maxPause.inMilliseconds} ms");
        }
        return SleepCommand(id, line, Duration(milliseconds: ms));
      case "wait":
        final seconds = words.length == 1
            ? double.tryParse(words.single)
            : null;
        // Also refuses NaN, Infinity and readings no session reaches.
        if (seconds == null || !(seconds >= 0 && seconds < _maxReading)) {
          return bad("wait takes the monotonic seconds to wait until");
        }
        return WaitCommand(
          id,
          line,
          Duration(microseconds: (seconds * 1e6).round()),
        );
      case "say":
        if (rest.isEmpty) return bad("say takes what to say");
        return SayCommand(id, line, rest);
      case "finish":
        return FinishCommand(id, line, rest);
    }
    return bad("not a command");
  }

  /// A year of seconds; the 60 s cap is the executor's, which knows the clock.
  static const _maxReading = 365 * 24 * 3600.0;

  static final _spaces = RegExp(r"\s+");
  static const _number = r"([+-]?\d+(?:\.\d+)?)";
  static final _point = RegExp("^$_number\\s*[, ]\\s*$_number(\\s.*)?\$");
  static final _scroll = RegExp(r"^([+-]?\d+)(?:\s*,\s*([+-]?\d+))?$");

  static MouseButton? _button(String word) => MouseButton.values
      .where((button) => button.name == word.toLowerCase())
      .firstOrNull;

  /// A signed coordinate is a step from the ghost cursor: no picture pixel is
  /// negative.
  static PicturePoint _pointOf(RegExpMatch match) {
    final x = match.group(1)!;
    final y = match.group(2)!;
    bool signed(String n) => n.startsWith("+") || n.startsWith("-");
    return PicturePoint(
      double.parse(x),
      double.parse(y),
      relative: signed(x) || signed(y),
    );
  }
}
