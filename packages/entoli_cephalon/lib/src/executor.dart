import "dart:async";

import "package:entoli_core/model/cephalon/cephalon_driver.dart";
import "package:entoli_core/model/cephalon/desktop_host.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/permission.dart" show ApproveMode;

import "command/command.dart";
import "status.dart";

/// Runs commands on a [DesktopHost], each under the approval mode, the ghost
/// cursor going ahead of the pointer actions. Pointer actions never take the
/// user's real pointer without asking, whatever the mode. The user's own
/// input does not stop it; only [stopAll] does.
class CephalonExecutor {
  CephalonExecutor(
    this.host, {
    required this._approve,
    required this._approveMode,
    Future<void> Function(Duration)? pause,
  }) : _pause = pause ?? Future<void>.delayed;

  final DesktopHost host;
  final CephalonApproval _approve;
  final ApproveMode Function() _approveMode;

  /// The status block's monotonic clock.
  final _since = Stopwatch()..start();
  final Future<void> Function(Duration) _pause;

  final status = CephalonStatusBlock();

  static const dragSteps = 10;

  /// Where the ghost cursor is, in desktop points. Null until it is placed.
  ({double x, double y})? _cursor;
  var _shown = false;

  /// What is held, as the model named it.
  final _held = <String, _Hold>{};

  /// Bumped by [stopAll]: a batch begun under an older one runs no further.
  var _generation = 0;
  var _stop = Completer<void>();

  /// The keys and buttons held, as the model named them.
  Set<String> get held => Set.unmodifiable(_held.keys);

  /// The ghost cursor in [picture]'s pixels.
  ({int x, int y})? cursorIn(DesktopPicture picture) {
    final at = _cursor;
    if (at == null) return null;
    final (:x, :y) = picture.fromDesktop(at.x, at.y);
    return (x: x.round(), y: y.round());
  }

  /// The status block to send with [picture].
  String statusBlock(DesktopPicture picture) => status.block(
    now: DateTime.now(),
    monotonic: _since.elapsed,
    held: held,
    cursor: cursorIn(picture),
  );

  /// A batch of commands decided on [decidedOn]. Commands in it run in the
  /// order they are given; [stopAll] stops the rest.
  CephalonBatch batch(DesktopPicture decidedOn) =>
      CephalonBatch._(this, decidedOn);

  Future<CommandResult> _run(
    CephalonCommand command,
    CephalonBatch batch,
  ) async {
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
    if (outcome != Outcome.done && command is! NotCommand) {
      batch._broken = true;
    }
    final result = CommandResult(
      command: command,
      outcome: outcome,
      path: path,
      detail: detail,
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

  Future<ActPath?> _execute(
    CephalonCommand command,
    CephalonBatch batch,
  ) async {
    _checkRunning(batch);
    if (command.touchesDesktop || command is MoveCommand) {
      final stale = await batch._staleness();
      if (stale != null) throw _Halt(Outcome.skipped, stale);
      _checkRunning(batch);
    }
    if (batch._broken &&
        (command.touchesDesktop ||
            command is MoveCommand ||
            command is FinishCommand)) {
      throw const _Halt(Outcome.skipped, "a command before it was not done");
    }
    final run = _Run(command, batch);
    switch (run.work) {
      case RealCommand():
        throw StateError("real within real: the parser refuses it");
      case BadCommand(:final reason):
        throw _Halt(Outcome.failed, reason);
      case SayCommand():
        return null;
      case FinishCommand() || ReleaseCommand():
        await _letGo();
        return null;
      case SleepCommand(:final duration):
        await _wait(duration, batch);
        return null;
      case WaitCommand(:final until):
        final ahead = until - _since.elapsed;
        if (ahead > maxPause) {
          throw _Halt(
            Outcome.failed,
            "wait is at most ${maxPause.inSeconds} s ahead",
          );
        }
        await _wait(ahead, batch);
        return null;
      case MoveCommand(:final to, :final speed):
        final at = _desktopPoint(to, batch.picture);
        if (_held.values.any((hold) => hold.button != null)) {
          return _dragTo(run, at, speed.over);
        }
        await _glide(at, speed.over, batch);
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
      case HoldCommand(:final key, :final button):
        final ActPath path;
        if (button == null) {
          path = await _act(run, KeyPress(key, hold: true, at: _cursor));
        } else {
          final at = await _ghostAhead();
          path = await _act(run, PointerButton(at.x, at.y, button, down: true));
        }
        _held[key] = (button: button, path: path);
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
    _held[button.name] = (button: button, path: path);
    try {
      await _dragTo(run, to, Speed.balanced.over);
      await _act(run, PointerButton(to.x, to.y, button, down: false));
      _held.remove(button.name);
      return path;
    } finally {
      if (_held.remove(button.name) case final hold?) await _lift(hold);
    }
  }

  /// Moves what a held button drags from the ghost cursor [to] there.
  Future<ActPath> _dragTo(
    _Run run,
    ({double x, double y}) to,
    Duration over,
  ) async {
    final from = await _ghostAhead();
    late ActPath path;
    for (var i = 1; i <= dragSteps; i++) {
      final t = i / dragSteps;
      final x = from.x + (to.x - from.x) * t;
      final y = from.y + (to.y - from.y) * t;
      // Asked for before the ghost sets off.
      await _clear(run, PointerMove(x, y));
      await _glide((x: x, y: y), over ~/ dragSteps, run.batch);
      path = await _act(run, PointerMove(x, y));
    }
    return path;
  }

  /// Lets go of a held button where the ghost cursor is. Best effort: it
  /// neither asks again nor hides a failure that led here.
  Future<void> _lift(_Hold hold) async {
    final (:button, :path) = hold;
    final at = _cursor;
    if (button == null || at == null) return;
    try {
      await host.act(
        PointerButton(at.x, at.y, button, down: false),
        allowed: {path},
      );
    } catch (e) {
      logFailure("cephalon", "could not let go of ${button.name}", e);
    }
  }

  /// Lets go of everything, a button first where it was dragged to.
  Future<void> _letGo() async {
    for (final hold in [..._held.values]) {
      await _lift(hold);
    }
    await _releaseAll();
  }

  /// Asks for [run], to start with [action], where the mode says to, and for
  /// the real pointer whatever the mode, once per command.
  Future<void> _clear(_Run run, DesktopAction action) async {
    if (run.cleared) return;
    run.realPointer =
        run.wantsReal ||
        _dragsReal(action) ||
        await host.onlyRealPointer(action, allowed: _background(run, action));
    _checkRunning(run.batch);
    if (run.realPointer || _approveMode() != ApproveMode.never) {
      await _ask(run);
    }
    run.cleared = true;
  }

  /// Whether [action] moves a button held with the user's own pointer, which
  /// nothing else can.
  bool _dragsReal(DesktopAction action) =>
      action is PointerMove &&
      _held.values.any(
        (hold) => hold.button != null && hold.path == ActPath.realPointer,
      );

  /// Runs [action] by a background path, or by the real pointer where [run]
  /// was cleared for it.
  Future<ActPath> _act(_Run run, DesktopAction action) async {
    final background = _background(run, action);
    await _clear(run, action);
    _checkRunning(run.batch);
    if (!run.realPointer) {
      try {
        return await host.act(action, allowed: background);
      } on NeedsRealPointer {
        run.realPointer = true;
        await _ask(run);
      }
    }
    return host.act(action, allowed: {...background, ActPath.realPointer});
  }

  /// The paths [action] may take without the user's pointer.
  Set<ActPath> _background(_Run run, DesktopAction action) {
    if (run.wantsReal) return const {};
    // Pressing a control through accessibility would lose what is held: a
    // click with cmd held has to arrive as input.
    if (action is PointerClick && _held.isNotEmpty) {
      return const {ActPath.targeted};
    }
    return ActPath.background;
  }

  Future<void> _ask(_Run run) async {
    final realPointer = run.realPointer;
    final allowed = await _unlessStopped(_request(run).then(_approve));
    if (allowed == null) throw _stopped;
    _checkRunning(run.batch);
    if (!allowed) {
      throw _Halt(
        Outcome.denied,
        realPointer ? "the user kept their pointer" : "the user said no",
      );
    }
  }

  /// [run] as it is asked for: under auto with what it acts on, unless it
  /// takes the real pointer, which is the user's alone to give.
  Future<CephalonRequest> _request(_Run run) async {
    final at = _cursor;
    String? on;
    if (at != null && !run.realPointer && _approveMode() == ApproveMode.auto) {
      try {
        on = await host.describe(at.x, at.y);
      } catch (e) {
        logFailure("cephalon", "could not tell what is under the cursor", e);
      }
      _checkRunning(run.batch);
    }
    return CephalonRequest(
      run.command.line,
      realPointer: run.realPointer,
      on: on,
    );
  }

  /// The ghost cursor put where the next pointer action lands.
  Future<({double x, double y})> _ghostAhead() async {
    final at = _cursor;
    if (at == null) {
      throw const _Halt(Outcome.failed, "no cursor yet: move first");
    }
    await host.ghost.moveTo(at.x, at.y);
    return at;
  }

  Future<void> _glide(
    ({double x, double y}) to,
    Duration over,
    CephalonBatch batch,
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

  Future<void> _wait(Duration duration, CephalonBatch batch) async {
    if (duration > Duration.zero) {
      final done = await _unlessStopped(_pause(duration).then((_) => true));
      if (done == null) throw _stopped;
    }
    _checkRunning(batch);
  }

  ({double x, double y}) _desktopPoint(PicturePoint point, DesktopPicture on) {
    if (!point.relative) return on.toDesktop(point.x, point.y);
    final from = _cursor;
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
    return now?.bounds == seen.bounds
        ? null
        : "stale: the displays changed since that picture";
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

  void _checkRunning(CephalonBatch batch) {
    if (!batch.running) throw _stopped;
  }

  static const _stopped = _Halt(Outcome.skipped, "stopped");
}

/// A batch of commands decided on one picture. Commands in it run in order,
/// and stop when [CephalonExecutor.stopAll] bumps the executor's generation.
final class CephalonBatch {
  CephalonBatch._(this._executor, this.picture)
    : _generation = _executor._generation;

  final CephalonExecutor _executor;
  final DesktopPicture picture;
  final int _generation;

  /// Whether this batch can still run: a stop bumps the generation.
  bool get running => _generation == _executor._generation;

  /// A command was not done, so what was to follow it is not either: it was
  /// decided as if it had been.
  var _broken = false;

  /// Asked once, by the batch's first command that needs it.
  Future<String?>? _stale;

  Future<String?> _staleness() => _stale ??= _executor._staleness(picture);

  Future<CommandResult> run(CephalonCommand command) =>
      _executor._run(command, this);
}

/// A key or button held, [button] null for a key, and how it went down.
typedef _Hold = ({MouseButton? button, ActPath path});

/// One command's run: what it was cleared for so far.
class _Run {
  _Run(this.command, this.batch);
  final CephalonCommand command;
  final CephalonBatch batch;

  /// The model asked for the real pointer itself.
  bool get wantsReal => command is RealCommand;

  /// What is to be done, by whichever pointer.
  CephalonCommand get work => switch (command) {
    RealCommand(:final command) => command,
    _ => command,
  };

  var cleared = false;
  var realPointer = false;
}

class _Halt implements Exception {
  const _Halt(this.outcome, this.detail);
  final Outcome outcome;
  final String detail;
}
