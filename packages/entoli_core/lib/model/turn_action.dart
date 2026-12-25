import "package:flutter/foundation.dart" show ValueListenable;

import "shell.dart" show ShellResult, ShellRun;

/// What the user may do to a call while it runs, besides stopping the turn:
/// stop it, or let it run on after its call is answered. One interface for the
/// command and sub-agent kinds, so a card offers the same things without
/// knowing which it is; a mirror implements it over its verbs.
abstract interface class CallControls {
  /// Whether the user may stop it without stopping the turn.
  bool get canStop;

  /// Whether the user may move it to the background.
  bool get canBackground;

  Future<void> stop();

  /// Move it to the background: the call is answered at once and the work
  /// runs on, reporting when it ends. False where not offered or already
  /// over.
  Future<bool> background();
}

/// One thing a turn's call is waiting on: its controls, and the answer the
/// call gives. The answer is the work's own result, or [backgroundAnswer]
/// once it has been moved to the background.
abstract interface class TurnAction implements CallControls {
  /// The call this answers.
  String get callId;

  /// The call's answer; completes when the work ends, or with
  /// [backgroundAnswer] once it is moved to the background.
  Future<ShellResult> get result;

  /// What the call answers with once the work is moved to the background.
  ShellResult get backgroundAnswer;

  /// What the work has printed so far, as it prints it; null where it prints
  /// nothing or nothing is watching.
  ValueListenable<String?>? get output;
}

/// A [ShellRun] as a [TurnAction]: a command the shell cannot leave running
/// on its own — the chat's persistent shell, a sub-agent's one-shot — so it
/// cannot be moved to the background, and a stop interrupts it.
final class ShellAction implements TurnAction {
  ShellAction(this.callId, this.run);

  @override
  final String callId;

  final ShellRun run;

  @override
  bool get canStop => true;

  @override
  bool get canBackground => false;

  @override
  Future<ShellResult> get result => run.result;

  @override
  ShellResult get backgroundAnswer => const ShellResult.failed(
    "A command run in this shell cannot be moved to the background.",
  );

  @override
  ValueListenable<String?>? get output => run.output;

  @override
  Future<void> stop() => run.kill();

  @override
  Future<bool> background() async => false;
}

/// An answer already known: a call that never ran, or one answered without
/// waiting on anything. Nothing is left to stop or move to the background.
final class SettledAction implements TurnAction {
  const SettledAction(this.callId, this._result);

  @override
  final String callId;

  final ShellResult _result;

  @override
  Future<ShellResult> get result => Future.value(_result);

  @override
  ShellResult get backgroundAnswer => _result;

  @override
  bool get canStop => false;

  @override
  bool get canBackground => false;

  @override
  ValueListenable<String?>? get output => null;

  @override
  Future<void> stop() async {}

  @override
  Future<bool> background() async => false;
}
