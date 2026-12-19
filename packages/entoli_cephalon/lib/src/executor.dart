import "dart:async";

import "package:entoli_core/model/cephalon/cephalon_driver.dart";
import "package:entoli_core/model/cephalon/desktop_host.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/permission.dart" show ApproveMode;

import "command/command.dart";
import "status.dart";

/// The wall clock and the monotonic one the status block reads.
class CephalonClock {
  CephalonClock() : _since = Stopwatch()..start();

  final Stopwatch _since;

  DateTime now() => DateTime.now();

  Duration get monotonic => _since.elapsed;
}

/// Runs commands on a [DesktopHost], each under the approval mode, the ghost
/// cursor going ahead of the pointer actions. Pointer actions never take the
/// user's real pointer without asking, whatever the mode. The user's own
/// input does not stop it; only [stopAll] does.
class CephalonExecutor {
  CephalonExecutor(
    this.host, {
    required this._approve,
    required this._approveMode,
    CephalonClock? clock,
    Future<void> Function(Duration)? pause,
  }) : clock = clock ?? CephalonClock(),
       _pause = pause ?? Future<void>.delayed;

  final DesktopHost host;
  final CephalonApproval _approve;
  final ApproveMode Function() _approveMode;
  final CephalonClock clock;
  final Future<void> Function(Duration) _pause;

  final status = CephalonStatus();

  static const dragSteps = 10;

  /// Where the ghost cursor is, in desktop points. Null until it is placed.
  ({double x, double y})? _cursor;
  var _shown = false;
  final _held = <String>{};

  /// Bumped by [stopAll]: a batch begun under an older one runs no further.
  var _generation = 0;
  var _stop = Completer<void>();
  _Batch? _batch;

  /// The keys and buttons held, as the model named them.
  Set<String> get held => Set.unmodifiable(_held);

  /// The ghost cursor in [picture]'s pixels.
  ({int x, int y})? cursorIn(DesktopPicture picture) {
    final at = _cursor;
    if (at == null) return null;
    final bounds = picture.display.bounds;
    return (
      x: ((at.x - bounds.left) * picture.width / bounds.width).round(),
      y: ((at.y - bounds.top) * picture.height / bounds.height).round(),
    );
  }

  /// The status block to send with [picture].
  String statusBlock(DesktopPicture picture) => status.block(
    now: clock.now(),
    monotonic: clock.monotonic,
    held: _held,
    cursor: cursorIn(picture),
  );

  /// Starts a batch of commands decided on [decidedOn]. [run] starts one
  /// itself for a picture it has not seen.
  void begin(DesktopPicture decidedOn) =>
      _batch = _Batch(decidedOn, _generation);

  Future<CommandResult> run(
    CephalonCommand command,
    DesktopPicture decidedOn,
  ) async {
    if (!identical(_batch?.picture, decidedOn)) begin(decidedOn);
    final batch = _batch!;
    final started = clock.monotonic;
    var outcome = Outcome.done;
    ActPath? path;
    var detail = "";
    try {
      path = await _execute(command, batch);
    } on _Halt catch (halt) {
      outcome = halt.outcome;
      detail = halt.detail;
    } on Object catch (e) {
      outcome = Outcome.failed;
      detail = "$e";
    }
    final result = CommandResult(
      command: command,
      outcome: outcome,
      path: path,
      detail: detail,
      started: started,
      took: clock.monotonic - started,
    );
    status.record(result);
    return result;
  }

  /// Cancels what waits on approval or sleeps, and the rest of the batch, and
  /// lets go of everything held.
  Future<void> stopAll() async {
    _generation++;
    final stop = _stop;
    _stop = Completer<void>();
    stop.complete();
    await _releaseAll();
  }

  Future<ActPath?> _execute(CephalonCommand command, _Batch batch) async {
    _checkRunning(batch);
    if (command.touchesDesktop || command is MoveCommand) {
      final stale = await (batch.stale ??= _staleness(batch.picture));
      if (stale != null) throw _Halt(Outcome.skipped, stale);
      _checkRunning(batch);
    }
    final run = _Run(command, batch);
    switch (command) {
      case BadCommand(:final reason):
        throw _Halt(Outcome.failed, reason);
      case SayCommand() || FinishCommand():
        return null;
      case SleepCommand(:final duration):
        await _wait(duration, batch);
        return null;
      case WaitCommand(:final until):
        await _wait(until - clock.monotonic, batch);
        return null;
      case ReleaseCommand():
        await _releaseAll();
        return null;
      case MoveCommand(:final to, :final speed):
        await _glide(_desktopPoint(to, batch.picture), speed.over, batch);
        return null;
      case ClickCommand(:final button, :final count):
        final at = await _ghostAhead();
        return _act(run, PointerClick(at.x, at.y, button, count: count));
      case ScrollCommand(:final dy, :final dx):
        final at = await _ghostAhead();
        return _act(run, PointerScroll(at.x, at.y, dy: dy, dx: dx));
      case DragCommand(:final to, :final button):
        return _drag(run, _desktopPoint(to, batch.picture), button);
      case PressCommand(:final key):
        return _act(run, KeyPress(key, at: _cursor));
      case HoldCommand(:final key):
        final button = MouseButton.values
            .where((b) => b.name == key.toLowerCase())
            .firstOrNull;
        final ActPath path;
        if (button == null) {
          path = await _act(run, KeyPress(key, down: true, at: _cursor));
        } else {
          final at = await _ghostAhead();
          path = await _act(run, PointerButton(at.x, at.y, button, down: true));
        }
        _held.add(key);
        return path;
      case TextCommand(:final text):
        return _act(run, TypeText(text, at: _cursor));
    }
  }

  Future<ActPath> _drag(
    _Run run,
    ({double x, double y}) to,
    MouseButton button,
  ) async {
    final from = await _ghostAhead();
    final path = await _act(
      run,
      PointerButton(from.x, from.y, button, down: true),
    );
    _held.add(button.name);
    final step = Speed.balanced.over ~/ dragSteps;
    for (var i = 1; i <= dragSteps; i++) {
      final t = i / dragSteps;
      final x = from.x + (to.x - from.x) * t;
      final y = from.y + (to.y - from.y) * t;
      await _glide((x: x, y: y), step, run.batch);
      await _act(run, PointerMove(x, y));
    }
    await _act(run, PointerButton(to.x, to.y, button, down: false));
    _held.remove(button.name);
    return path;
  }

  /// Runs [action] by a background path, asking first where the mode says
  /// to, and for the real pointer whatever the mode, once per command.
  Future<ActPath> _act(_Run run, DesktopAction action) async {
    if (!run.cleared && _approveMode() == ApproveMode.ask) {
      await _ask(run, realPointer: false);
    }
    run.cleared = true;
    _checkRunning(run.batch);
    if (!run.realPointer) {
      try {
        return await host.act(action);
      } on NeedsRealPointer {
        await _ask(run, realPointer: true);
        run.realPointer = true;
      }
    }
    return host.act(
      action,
      allowed: {...ActPath.background, ActPath.realPointer},
    );
  }

  Future<void> _ask(_Run run, {required bool realPointer}) async {
    final allowed = await _unlessStopped(
      _approve(CephalonRequest(run.command.line, realPointer: realPointer)),
    );
    if (allowed == null) throw _stopped;
    _checkRunning(run.batch);
    if (!allowed) {
      throw _Halt(
        Outcome.denied,
        realPointer ? "the user kept their pointer" : "the user said no",
      );
    }
  }

  /// The ghost cursor put where the next pointer action lands.
  Future<({double x, double y})> _ghostAhead() async {
    final at = _cursor ?? host.ghost.position;
    if (at == null) {
      throw const _Halt(Outcome.failed, "no cursor yet: move first");
    }
    _cursor = at;
    await host.ghost.moveTo(at.x, at.y);
    return at;
  }

  Future<void> _glide(
    ({double x, double y}) to,
    Duration over,
    _Batch batch,
  ) async {
    if (!_shown) {
      _shown = true;
      await host.ghost.show();
    }
    _cursor = to;
    await Future.wait([
      host.ghost.moveTo(to.x, to.y, over: over),
      _wait(over, batch),
    ]);
  }

  Future<void> _wait(Duration duration, _Batch batch) async {
    if (duration > Duration.zero) {
      final done = await _unlessStopped(_pause(duration).then((_) => true));
      if (done == null) throw _stopped;
    }
    _checkRunning(batch);
  }

  ({double x, double y}) _desktopPoint(PicturePoint point, DesktopPicture on) {
    if (!point.relative) return on.toDesktop(point.x, point.y);
    final from = _cursor ?? host.ghost.position;
    if (from == null) {
      throw const _Halt(
        Outcome.failed,
        "no cursor yet: give an absolute point",
      );
    }
    final bounds = on.display.bounds;
    return (
      x: from.x + point.x * bounds.width / on.width,
      y: from.y + point.y * bounds.height / on.height,
    );
  }

  /// Why [picture] no longer shows the desktop, where it does not.
  Future<String?> _staleness(DesktopPicture picture) async {
    final List<DesktopDisplay> displays;
    try {
      displays = await host.displays();
    } catch (e) {
      logFailure("cephalon", "the displays could not be listed", e);
      return null;
    }
    final seen = picture.display;
    final now = displays.where((d) => d.id == seen.id).firstOrNull;
    final same =
        now != null &&
        now.bounds.left == seen.bounds.left &&
        now.bounds.top == seen.bounds.top &&
        now.bounds.width == seen.bounds.width &&
        now.bounds.height == seen.bounds.height;
    return same ? null : "stale: the displays changed since that picture";
  }

  Future<void> _releaseAll() async {
    _held.clear();
    try {
      await host.releaseAll();
    } catch (e) {
      logFailure("cephalon", "could not let go of what was held", e);
    }
  }

  Future<T?> _unlessStopped<T extends Object>(Future<T> work) =>
      Future.any<T?>([work, _stop.future.then((_) => null)]);

  void _checkRunning(_Batch batch) {
    if (batch.generation != _generation) throw _stopped;
  }

  static const _stopped = _Halt(Outcome.skipped, "stopped");
}

class _Batch {
  _Batch(this.picture, this.generation);
  final DesktopPicture picture;
  final int generation;

  /// Asked once, by the batch's first command that needs it.
  Future<String?>? stale;
}

/// One command's run: what it was cleared for so far.
class _Run {
  _Run(this.command, this.batch);
  final CephalonCommand command;
  final _Batch batch;
  var cleared = false;
  var realPointer = false;
}

class _Halt implements Exception {
  const _Halt(this.outcome, this.detail);
  final Outcome outcome;
  final String detail;
}
