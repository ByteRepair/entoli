import "dart:async";

import "package:entoli_core/model/cephalon/cephalon_driver.dart";
import "package:entoli_core/model/l10n/translation.dart";

import "../command/command.dart";
import "../status.dart";

/// Both drivers' answer to a hand-off with nothing new to hand off.
const nothingToHandOff =
    "Nothing was handed off: the user said nothing new since the last one.";

/// What one driver reports: nothing follows its [CephalonEnded].
class CephalonEvents {
  final _events = StreamController<CephalonEvent>();

  Stream<CephalonEvent> get stream => _events.stream;

  bool get ended => _events.isClosed;

  void add(CephalonEvent event) {
    if (!_events.isClosed) _events.add(event);
  }

  /// [result] as the chat is told it.
  void report(CommandResult result) => add(switch (result) {
    CommandResult(outcome: Outcome.done, command: SayCommand(:final text)) =>
      CephalonSaid(text),
    CommandResult(
      outcome: Outcome.done,
      command: FinishCommand(:final summary),
    ) =>
      CephalonFinished(summary),
    _ => CephalonActed(result.command.line, result.summary),
  });

  void end([Phrase? error]) {
    if (_events.isClosed) return;
    _events.add(CephalonEnded(error));
    unawaited(_events.close());
  }
}
