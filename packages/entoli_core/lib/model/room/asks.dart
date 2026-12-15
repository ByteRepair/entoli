import "dart:async";

import "../answer.dart";
import "../chat_log.dart" show TurnEnd;
import "../models.dart";
import "../sub_agent_log.dart" show replyTo;
import "turn.dart";

/// What callers of `ChatRoom.ask` wait on, by the say they asked with: its
/// answer, and a stop held for a turn that has not begun.
final class Asks {
  final _answers = <String, Completer<Answer>>{};
  final _stops = <String, Stop>{};
  var _stopHeld = Completer<void>();

  Future<Answer> awaiting(String sayId) =>
      (_answers[sayId] ??= Completer<Answer>()).future;

  /// The says still waiting on their answer.
  List<String> get waitedOn => [..._answers.keys];

  void answer(String sayId, Answer answer) =>
      _answers.remove(sayId)?.complete(answer);

  /// The turn that wrote [replyId] is over, [end] how: whoever asked with
  /// the say it answered has their answer. [thread] is the conversation now.
  void turnEnded(List<Message> thread, String replyId, TurnEnd? end) {
    for (final sayId in waitedOn) {
      final reply = replyTo(thread, sayId);
      if (reply?.id == replyId) answer(sayId, Answer(reply, end));
    }
  }

  /// The round stopped, and what it had not reached is thrown away: every
  /// say nobody is answering any more gets what there is. [answering] says
  /// whether a reply's turn still runs.
  void roundStopped(
    List<Message> thread,
    TurnEnd end, {
    required bool Function(String replyId) answering,
  }) {
    for (final sayId in waitedOn) {
      final reply = replyTo(thread, sayId);
      if (reply == null) {
        answer(sayId, const Answer.none());
      } else if (!answering(reply.id)) {
        answer(sayId, Answer(reply, end));
      }
    }
  }

  /// Stop the turn answering [sayId] as it begins.
  void holdStop(String sayId, Stop how) {
    _stops[sayId] = how;
    _stopHeld.complete();
    _stopHeld = Completer<void>();
  }

  bool holdsStop(String sayId) => _stops.containsKey(sayId);

  /// Completes as the next stop is held.
  Future<void> get stopHeld => _stopHeld.future;

  /// The stop held for [sayId], let go of; null where none was.
  Stop? takeStop(String? sayId) => _stops.remove(sayId);

  /// Nobody is left to answer: every wait ends with nothing.
  void close() {
    for (final answer in _answers.values) {
      answer.complete(const Answer.none());
    }
    _answers.clear();
  }
}
