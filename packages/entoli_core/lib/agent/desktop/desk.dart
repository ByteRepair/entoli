import "dart:async";
import "dart:math" show min;
import "dart:ui" show Offset;

import "package:flutter/foundation.dart" show listEquals;

import "../../model/desktop/desktop_host.dart";
import "../../model/live_voice.dart";
import "../../model/log.dart";
import "command.dart";
import "desk_prompt.dart";
import "desk_safety.dart";
import "drawing.dart";
import "status.dart";

/// Where a model drives the desktop, as a person at it would, for either
/// driver: it shows the model the screen ([LiveSight]), lends it the
/// `desktop` tool, and runs what it writes there against the [DesktopHost].
///
/// A reply's commands run only on a picture the user has not acted since,
/// only once the [DeskSafety] check passes, and only until the user touches
/// the mouse or keyboard: they come first.
class Desk implements LiveWork, LiveSight, DeskHands {
  Desk(
    this._host, {
    required this._safety,
    required this._onHangUp,
    Duration Function()? monotonic,
    DateTime Function()? now,
  }) : _monotonic = monotonic ?? _clock(),
       _now = now ?? DateTime.now;

  final DesktopHost _host;
  final DeskSafety _safety;
  final void Function() _onHangUp;
  final Duration Function() _monotonic;
  final DateTime Function() _now;

  /// The model sees the screen as video, the tool's answers without a
  /// picture.
  var watches = false;

  /// The large view's width in pixels.
  static const pictureWidth = 1280;

  final _parser = CommandParser();
  final _status = DeskStatus();
  StreamSubscription<UserTouch>? _touching;

  /// The picture the model saw last, and when on the monotonic clock.
  DesktopPicture? _seen;
  Duration? _seenAt;
  List<DesktopDisplay>? _displays;

  /// Said with the next picture: the display changed, or the user took over.
  final _notices = <String>[];

  /// The display a click on its thumbnail asked to see, until the mouse
  /// moves there.
  int? _peek;

  /// The cursor in picture pixels, and whether it rests on a thumbnail.
  var _cursor = Offset.zero;
  int? _parkedOn;

  final _held = <String>{};
  Duration? _touchedAt;
  Duration? _roundTrip;

  /// The reply running, cut short when the user touches anything.
  Completer<void>? _touched;
  Completer<String>? _confirming;

  /// The reply before, which the next waits for: a live model may call
  /// again before the last call is answered.
  Future<void> _replying = Future.value();

  late final _drawing = Drawing(_host);

  @override
  Duration get cadence => const Duration(seconds: 1);

  @override
  String get instructions =>
      deskInstructions(watches: watches, hotkeys: _host.hotkeys.keys);

  @override
  late final List<LiveTool> tools = [_DeskTool(this)];

  @override
  LiveSight get sight => this;

  @override
  Future<void> begin({required bool watches}) async {
    this.watches = watches;
    final permissions = await _host.permissions();
    if (!permissions.all) {
      throw const DesktopFailure(
        "Cephalon needs Screen Recording and Accessibility.",
      );
    }
    _touching = _host.touches.listen(_onTouch);
    await _host.watch(true);
    await _host.showCursor(true);
  }

  @override
  Future<void> end() async {
    _touched?.complete();
    await _touching?.cancel();
    await _host.releaseAll();
    _held.clear();
    await _drawing.clear();
    await _host.pointCursor(0);
    await _host.watch(false);
    await _host.showCursor(false);
  }

  void _onTouch(UserTouch touch) {
    if (_confirming case final confirming? when touch.key != null) {
      if (!confirming.isCompleted) confirming.complete(touch.key!);
      return;
    }
    _touchedAt = _monotonic();
    final running = _touched;
    if (running == null || running.isCompleted) return;
    running.complete();
    if (_confirming case final confirming? when !confirming.isCompleted) {
      confirming.complete("touched");
    }
    unawaited(releaseAll());
    _notices.add(
      "The user used the ${touch.scope.name}. The rest of the affected reply "
      "was skipped. All held keys, modifiers, and mouse buttons were "
      "released. Earlier commands may already have taken effect. Use this "
      "picture to decide what to do next. Do not repeat those actions "
      "blindly.",
    );
  }

  // The picture.

  @override
  Future<LivePicture?> look() async {
    try {
      final displays = await _host.displays();
      if (_displays != null && !listEquals(displays, _displays)) {
        _peek = null;
        _notices.add(
          "Continue the unfinished tasks silently using the new picture. "
          "The display changed, and earlier actions may already have taken "
          "effect. Verify their effects before repeating an action and use "
          "only current coordinates.",
        );
      }
      _displays = displays;
      final pointer = await _host.pointer();
      final mouseDisplay = displays
          .where((d) => d.frame.contains(pointer))
          .firstOrNull;
      final picture = await _host.capture(
        active: _peek ?? mouseDisplay?.id ?? displays.first.id,
        width: pictureWidth,
      );
      _seen = picture;
      _seenAt = _monotonic();
      if (_parkedOn == null && picture.active.frame.contains(pointer)) {
        _cursor = picture.active.toPicture(pointer);
      }
      // Video takes no words: what would go with the picture goes with the
      // next answer instead.
      return LivePicture(
        picture.jpeg,
        caption: watches ? "" : await _caption(picture),
      );
    } catch (e) {
      logFailure("cephalon", "the screen was not captured", e);
      return null;
    }
  }

  Future<String> _caption(DesktopPicture picture) async {
    final focus = await _host.focus();
    final notices = [..._notices];
    _notices.clear();
    return [
      ...notices,
      if (picture.views.length > 1) _layout(picture),
      if (focus.element case final element?)
        "The focused UI element is $element.",
      if (focus.selectedText case final selected? when selected.isNotEmpty)
        "Selected text: ```$selected```\nPay special attention to the "
            "content selected by the user.",
      "Mouse: ${_cursor.dx.round()},${_cursor.dy.round()}",
      _statusBlock(),
    ].join("\n\n");
  }

  String _layout(DesktopPicture picture) =>
      "Active view at top left (${picture.active.pixels.width.round()} px). "
      "The large view follows the mouse by default. The red thumbnail "
      "outline marks the mouse's display. The user may be looking "
      "elsewhere. Peek to find relevant windows. Thumbnails may be stale "
      "or gray. Click a thumbnail (move X,Y then click) to peek. Wait for a "
      "fresh picture. Do not mention this internal view to the user. IDs "
      "in thumbnail order: ${picture.views.skip(1).map((v) => v.display).join(", ")}.";

  String _statusBlock() => _status.block(
    now: _now(),
    monotonic: _monotonic(),
    frame: _seenAt,
    roundTrip: _roundTrip,
    held: _held,
  );

  // A reply.

  /// Runs the commands in [text], what came of each told back.
  Future<String> act(String text) async {
    final arrived = _monotonic();
    final commands = _parser.parse(text);
    if (commands.any((c) => c is CancelConfirmCommand)) {
      if (_confirming case final confirming? when !confirming.isCompleted) {
        confirming.complete("cancelled");
      }
    }
    final before = _replying;
    final done = Completer<void>();
    _replying = done.future;
    try {
      await before;
      final results = await _run(commands, arrived);
      _roundTrip = _seenAt == null ? null : arrived - _seenAt!;
      if (commands.any((c) => c is HangUpCommand)) {
        scheduleMicrotask(_onHangUp);
      }
      return [
        if (results.isEmpty) "No commands.",
        for (final result in results) result.report,
        if (watches && _seen != null) await _caption(_seen!),
      ].join("\n");
    } finally {
      done.complete();
    }
  }

  Future<List<CommandResult>> _run(
    List<DeskCommand> commands,
    Duration arrived,
  ) async {
    List<CommandResult> all(Outcome outcome, String detail) => [
      for (final command in commands) CommandResult(command, outcome, detail),
    ];
    final seenAt = _seenAt;
    if (_seen == null || seenAt == null) {
      return all(Outcome.skipped, "stale_context");
    }
    if (_touchedAt case final touched? when touched > seenAt) {
      return all(Outcome.skipped, "stale_context");
    }
    if (commands.any((c) => c.acts)) {
      final check = await _safety.check(await _describe(commands));
      if (_touchedAt case final touched? when touched > arrived) {
        return all(Outcome.cancelled, "user_input during the safety check");
      }
      if (!check.passes) {
        return all(
          check.outcome == SafetyOutcome.cancelled
              ? Outcome.cancelled
              : Outcome.blocked,
          check.explanation,
        );
      }
    }
    final touched = _touched = Completer<void>();
    final results = <CommandResult>[];
    String? skip;
    for (final command in commands) {
      if (touched.isCompleted) skip ??= "user_input";
      if (skip != null) {
        results.add(CommandResult(command, Outcome.skipped, skip));
        continue;
      }
      try {
        final found = await command.run(this);
        if (touched.isCompleted && command.acts) {
          results.add(CommandResult(command, Outcome.skipped, "user_input"));
          continue;
        }
        final outcome = found == "cancelled" ? Outcome.cancelled : Outcome.done;
        results.add(
          CommandResult(
            command,
            outcome,
            outcome == Outcome.done ? found : null,
          ),
        );
        if (outcome == Outcome.done) _status.confirm(command, _monotonic());
        if (outcome == Outcome.cancelled) skip = "the user cancelled";
        if (command.ends) skip = "after ${command.line.split(" ").first}";
      } on DesktopFailure catch (e) {
        results.add(CommandResult(command, Outcome.failed, e.message));
        skip = "an earlier command failed";
      }
    }
    _touched = null;
    return results;
  }

  /// What the safety check is shown of [commands]: each that acts, with
  /// what it acts on.
  Future<List<String>> _describe(List<DeskCommand> commands) async {
    final focus = await _host.focus();
    final focused = focus.element ?? "nothing known";
    var cursor = _cursor;
    final described = <String>[];
    for (final command in commands) {
      switch (command) {
        case MoveCommand():
          cursor = command.from(cursor);
        case ConfirmCommand(:final x, :final y):
          cursor = Offset(x, y);
          described.add("${command.line}: on ${await _under(cursor)}");
        case ClickCommand() || DragCommand():
          described.add("${command.line}: on ${await _under(cursor)}");
        case TextCommand() || PressCommand() || HoldCommand():
          described.add("${command.line}: into $focused");
        case HotkeyCommand(:final name):
          described.add("${command.line}: ${_host.hotkeys[name] ?? "unknown"}");
        default:
      }
    }
    return described;
  }

  Future<String> _under(Offset pixel) async {
    final view = _seen?.viewAt(pixel);
    if (view == null) return "nothing: outside the picture";
    if (view != _seen!.active) {
      return "the thumbnail of display ${view.display}";
    }
    return await _host.elementAt(view.toDesktop(pixel)) ?? "an unnamed spot";
  }

  // The hands.

  @override
  Offset get cursor => _cursor;

  @override
  Duration get monotonic => _monotonic();

  @override
  Future<void> move(Offset to, {required double speed}) async {
    final picture = _seen!;
    final view = picture.viewAt(to);
    if (view == null) throw const DesktopFailure("outside the picture");
    _cursor = to;
    if (view != picture.active) {
      _parkedOn = view.display;
      return;
    }
    _parkedOn = null;
    final point = view.toDesktop(to);
    final from = await _host.pointer();
    final distance = (point - from).distance;
    final over = Duration(
      milliseconds: min(2000, (distance / speed * 1000).round()),
    );
    await _host.glide(point, over);
    // The mouse is on the display looked at, which the view follows now.
    _peek = null;
  }

  @override
  Future<String?> click(DesktopButton button) async {
    if (_parkedOn case final display?) {
      _peek = display;
      return "peeked at display $display: wait for a fresh picture";
    }
    await _host.button(button, down: true);
    await _host.button(button, down: false);
    return null;
  }

  @override
  Future<void> hold(DesktopButton button) async {
    await _host.button(button, down: true);
    _held.add(button.name);
  }

  @override
  Future<void> scroll(int dy, int dx) => _host.scroll(dy, dx);

  @override
  Future<void> press(String chord) async {
    await _host.key(chord, down: true);
    await _host.key(chord, down: false);
  }

  @override
  Future<void> holdKey(String chord) async {
    await _host.key(chord, down: true);
    _held.add(chord);
  }

  @override
  Future<void> releaseAll() async {
    _held.clear();
    await _host.releaseAll();
  }

  @override
  Future<void> type(String text) => _host.type(text);

  @override
  String? hotkey(String name) => _host.hotkeys[name];

  @override
  Future<void> pause(Duration pause) => Future.any([
    Future<void>.delayed(pause),
    if (_touched case final touched?) touched.future,
  ]);

  @override
  Future<bool> confirm(Offset at, Duration review) async {
    await move(at, speed: Speed.balanced.pointsPerSecond);
    final answer = _confirming = Completer<String>();
    await _host.confirming(true);
    try {
      final key = await Future.any([
        answer.future,
        Future.delayed(review, () => "elapsed"),
      ]);
      if (key != "elapsed" && key != "tab") return false;
    } finally {
      _confirming = null;
      await _host.confirming(false);
    }
    await click(DesktopButton.left);
    return true;
  }

  @override
  Future<void> pointCursor(double degrees) => _host.pointCursor(degrees);

  @override
  Future<void> mark(DesktopMark mark) =>
      _drawing.add(mark.placed(_seen!.active));

  @override
  Future<void> clearMarks() => _drawing.clear();

  @override
  Future<String> inspect() async {
    final focus = await _host.focus();
    return [
      "focused: ${focus.element ?? "nothing known"}",
      "under the mouse: ${await _under(_cursor)}",
      if (focus.selectedText case final text? when text.isNotEmpty)
        "selected: $text",
    ].join("; ");
  }
}

/// The tool a driving model acts with.
class _DeskTool implements LiveTool {
  _DeskTool(this._desk);

  final Desk _desk;

  @override
  String get name => desktopToolName;

  @override
  String get description =>
      "Act on the user's computer: run commands, one a line, in order. "
      "Answers what came of each.";

  @override
  Map<String, dynamic> get schema => const {
    "type": "object",
    "properties": {
      "commands": {
        "type": "string",
        "description": "Command lines, one a line.",
      },
    },
    "required": ["commands"],
  };

  @override
  Future<String> run(Map<dynamic, dynamic> arguments) =>
      _desk.act("${arguments["commands"] ?? ""}");
}

Duration Function() _clock() {
  final watch = Stopwatch()..start();
  return () => watch.elapsed;
}
