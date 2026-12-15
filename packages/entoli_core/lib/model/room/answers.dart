import "dart:async";

import "../answer.dart";
import "../chat_log.dart" show TurnEnd;
import "../models.dart";
import "../sub_agent_log.dart" show replyTo;
import "room_view.dart";
import "turn.dart";

/// The answers callers of `ChatRoom.ask` wait on, by the say they asked
/// with.
final class Answers {
  Answers(this._view, this._turns);

  final RoomView _view;
  final Turns _turns;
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

  /// The round stopped, and what it had not reached is thrown away: every
  /// say nobody is answering any more gets what there is.
  void roundStopped(TurnEnd end) {
    for (final sayId in [..._waits.keys]) {
      final reply = replyTo(_thread, sayId);
      if (reply == null) {
        _answer(sayId, const Answer.none());
      } else if (_turns[reply.id] == null) {
        _answer(sayId, Answer(reply, end));
      }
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
