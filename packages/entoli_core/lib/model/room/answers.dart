import "dart:async";

import "../answer.dart";
import "../chat_log.dart" show TurnEnd;
import "../models.dart";
import "../sub_agent_log.dart" show replyTo;
import "room_view.dart";

/// The answers callers of `ChatRoom.ask` wait on, by the say they asked
/// with.
final class Answers {
  Answers(this._view);

  final RoomView _view;
  final _waits = <String, Completer<Answer>>{};

  List<Message> get _thread => _view.chat?.messages ?? const [];

  Future<Answer> awaiting(String sayId) =>
      (_waits[sayId] ??= Completer<Answer>()).future;

  void _answer(String sayId, Answer answer) =>
      _waits.remove(sayId)?.complete(answer);

  /// Nothing will answer [sayId] now: its answer is what the log holds.
  void unanswered(String sayId) =>
      _answer(sayId, Answer(replyTo(_thread, sayId), null));

  /// The turn that wrote [replyId] is over, [end] how: whoever asked with
  /// the say it answered has their answer.
  void turnEnded(String replyId, TurnEnd? end) {
    for (final sayId in [..._waits.keys]) {
      final reply = replyTo(_thread, sayId);
      if (reply?.id == replyId) _answer(sayId, Answer(reply, end));
    }
  }

  /// The round is over, and what it had not reached is thrown away: a say
  /// no reply answers gets nothing. One a reply answers is told at that
  /// turn's own end.
  void roundOver() {
    for (final sayId in [..._waits.keys]) {
      if (replyTo(_thread, sayId) == null) _answer(sayId, const Answer.none());
    }
  }

  /// Nobody is left to answer: every wait ends with nothing.
  void close() {
    for (final wait in _waits.values) {
      wait.complete(const Answer.none());
    }
    _waits.clear();
  }
}
