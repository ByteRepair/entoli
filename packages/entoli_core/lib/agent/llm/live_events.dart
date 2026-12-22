import "dart:async";
import "dart:collection";

import "../../model/l10n/translation.dart";
import "../../model/live_voice.dart";
import "../../model/log.dart";

/// What one [LiveSession] reports: nothing follows its [LiveEnded], however
/// late the service goes on talking.
class LiveEvents {
  final _events = StreamController<LiveEvent>();

  Stream<LiveEvent> get stream => _events.stream;

  void add(LiveEvent event) {
    if (!_events.isClosed) _events.add(event);
  }

  void end([Phrase? error]) {
    if (_events.isClosed) return;
    _events.add(LiveEnded(error));
    unawaited(_events.close());
  }
}

/// What the user said, for a service that puts each utterance into words after
/// answering it; an answer is held until the utterances it answers are written
/// down, and the answers before it are out.
class HeardWords {
  HeardWords(this._report);

  final void Function(LiveEvent) _report;

  /// The utterances nothing has answered yet, by the service's id. Null until
  /// they are in words.
  var _unanswered = <String, String?>{};

  final _answers = Queue<_HeldAnswer>();

  /// An utterance the service never puts into words would hold every answer
  /// after it.
  Timer? _overdue;
  static const _wordsWithin = Duration(seconds: 5);

  void spoken(String utterance) => _unanswered[utterance] = null;

  void written(String utterance, String words) {
    for (final heard in [
      for (final answer in _answers) answer.heard,
      _unanswered,
    ]) {
      if (heard.containsKey(utterance)) heard[utterance] = words.trim();
    }
    _release();
  }

  /// [answer] is to everything said since the last one.
  void answered(LiveEvent Function(String heard) answer) {
    _answers.add(_HeldAnswer(_unanswered, answer));
    _unanswered = {};
    _release();
  }

  void close() => _overdue?.cancel();

  void _release() {
    while (_answers.firstOrNull?.ready ?? false) {
      _overdue?.cancel();
      _overdue = null;
      _report(_answers.removeFirst().event);
    }
    if (_answers.isNotEmpty) _overdue ??= Timer(_wordsWithin, _giveUp);
  }

  void _giveUp() {
    logFailure("voice", "an utterance was never put into words");
    _overdue = null;
    _answers.first.heard.updateAll((_, words) => words ?? "");
    _release();
  }
}

class _HeldAnswer {
  _HeldAnswer(this.heard, this._answer);

  final Map<String, String?> heard;
  final LiveEvent Function(String heard) _answer;

  bool get ready => !heard.containsValue(null);

  LiveEvent get event => _answer(
    heard.values.nonNulls.where((words) => words.isNotEmpty).join(" "),
  );
}
