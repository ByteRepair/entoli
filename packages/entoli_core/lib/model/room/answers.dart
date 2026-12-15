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

  /// The waits of turns off the table and not yet put away.
  final _owed = <Turn, List<Completer<Answer>>>{};

  List<Message> get _thread => _view.chat?.messages ?? const [];

  Future<Answer> awaiting(String sayId) =>
      (_waits[sayId] ??= Completer<Answer>()).future;

  void _answer(String sayId, Answer answer) =>
      _waits.remove(sayId)?.complete(answer);

  /// Nothing will answer [sayId] now: its answer is what the log holds.
  void unanswered(String sayId) =>
      _answer(sayId, Answer(replyTo(_thread, sayId), null));

  /// [turn] has left the table: whoever asked with the say it answered, or
  /// with one it read while it worked, is its to answer from here, whatever
  /// is dropped before the room has put it away. Not whoever asked with a
  /// say still waiting behind it, which its own turn answers.
  void turnLeft(Turn turn) {
    final heard = {
      // A sub-agent's transcript from before follow-ups names its one reply
      // after its say.
      turn.replyId,
      ?turn.answers,
      for (final part in _replyOf(turn)?.parts ?? const <MessagePart>[])
        if (part is SteerPart) part.message.id,
    };
    _owed[turn] = [for (final sayId in heard) ?_waits.remove(sayId)];
  }

  /// [turn] is put away, [end] how: those it owes have their answer.
  void turnEnded(Turn turn, TurnEnd? end) {
    final answer = Answer(_replyOf(turn), end);
    for (final wait in _owed.remove(turn) ?? const <Completer<Answer>>[]) {
      wait.complete(answer);
    }
  }

  Message? _replyOf(Turn turn) =>
      _thread.firstWhereOrNull((m) => m.id == turn.replyId);

  /// Nothing answers [says]: dropped before their turn, or taken back.
  void unsent(List<Message> says) {
    for (final say in says) {
      _answer(say.id, const Answer.none());
    }
  }

  /// Nobody is left to answer: every wait ends with nothing.
  void close() {
    for (final wait in [..._waits.values, ..._owed.values.flattened]) {
      wait.complete(const Answer.none());
    }
    _waits.clear();
    _owed.clear();
  }
}
