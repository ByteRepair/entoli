import "dart:async";

import "package:entoli_core/model/live_voice.dart";

import "../command/command.dart";
import "../status.dart";

/// Both drivers' answer to a hand-off with nothing new to hand off.
const nothingToHandOff =
    "Nothing was handed off: the user said nothing new since the last one.";

/// What a driver reports as a [LiveSession]. Its words and its actions are
/// gathered into one answer to what the user asked, which lands as it rests.
class DriverReports {
  final _events = StreamController<LiveEvent>();
  final _asked = <String>[];
  final _said = <String>[];
  final _acted = <String>[];

  /// A hand-off's result is still to come: what is said meanwhile goes with
  /// the answer to it.
  var _awaiting = false;

  Stream<LiveEvent> get stream => _events.stream;
  bool get ended => _events.isClosed;
  String get asking => _asked.join("\n");

  void add(LiveEvent event) {
    if (!ended) _events.add(event);
  }

  /// The user typed [words]. They join others that still wait on an answer,
  /// but not an answer that came after those.
  void typed(String words) {
    if (_asked.isEmpty) _land();
    heard(words);
  }

  /// The driver heard [words] itself, in order with its answers.
  void heard(String words) {
    if (words.isEmpty) return;
    _asked.add(words);
    add(const Working(true));
  }

  void said(String words) {
    if (words.isNotEmpty) _said.add(words);
  }

  void ran(CommandResult result) {
    switch (result) {
      case CommandResult(
        outcome: Outcome.done,
        command: SayCommand(:final text),
      ):
        said(text);
      case CommandResult(
        outcome: Outcome.done,
        command: FinishCommand(:final summary),
      ):
        finish(summary);
      default:
        _acted.add("- `${result.command.line}`: ${result.summary}");
        add(const Working(true));
    }
  }

  /// [words], the user's own, go to the agent: an ordinary message of the
  /// chat, which the answer does not repeat.
  void handOff(String id, String words) {
    _asked.removeWhere(words.contains);
    _awaiting = true;
    add(HandedOff(id, heard: words));
  }

  /// What came of the hand-off is known.
  void handedBack() => _awaiting = false;

  /// The task is done, as [summary] says.
  void finish(String summary) {
    said(summary);
    _land();
    add(const Working(false));
  }

  /// The model waits for the user, the task finished or not.
  void rest() {
    if (!_awaiting) finish("");
  }

  void _land() {
    if (_said.isEmpty && _acted.isEmpty) return;
    add(
      Answered(
        heard: asking,
        said: [..._said, if (_acted.isNotEmpty) _acted.join("\n")].join("\n\n"),
      ),
    );
    _asked.clear();
    _said.clear();
    _acted.clear();
  }

  /// Nothing follows this, nor [error], which the app has the words for.
  void end([Object? error]) {
    if (ended) return;
    _land();
    error == null ? add(const LiveEnded()) : _events.addError(error);
    unawaited(_events.close());
  }
}
