import "dart:async";

import "package:collection/collection.dart";

import "../answer.dart";
import "../chat_log.dart" show TurnEnd;
import "../models.dart";
import "../sub_agent_log.dart" show replyTo;
import "room_view.dart";
import "turn.dart";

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

  /// [turn] is over, [end] how: whoever asked with the say it answered, or
  /// with one it read while it worked, has their answer. Not whoever asked
  /// with a say still waiting behind it, which its own turn answers.
  void turnEnded(Turn turn, TurnEnd? end) {
    final reply = _thread.firstWhereOrNull((m) => m.id == turn.replyId);
    final heard = {
      // A sub-agent's transcript from before follow-ups names its one reply
      // after its say.
      turn.replyId,
      ?turn.answers,
      for (final part in reply?.parts ?? const <MessagePart>[])
        if (part is SteerPart) part.message.id,
    };
    for (final sayId in heard) {
      _answer(sayId, Answer(reply, end));
    }
  }

  /// [says] are on the log with nothing to answer them: stopped or failed
  /// before their turn.
  void unsent(List<Message> says) {
    for (final say in says) {
      _answer(say.id, const Answer.none());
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
