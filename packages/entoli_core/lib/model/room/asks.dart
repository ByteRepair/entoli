import "dart:async";

import "../answer.dart";
import "../chat_log.dart";
import "../models.dart";
import "../sub_agent_log.dart" show replyTo;
import "room_log.dart";
import "room_view.dart";
import "turn.dart";

/// The stops held for turns that have not begun, as whoever asked for one
/// reads them.
abstract interface class HeldStops {
  bool holds(String sayId);

  /// Completes as the next stop is held: a caller waiting on something else
  /// before it asks looks again.
  Future<void> get next;

  /// The stop held for [sayId] is no longer wanted.
  void drop(String sayId);
}

/// What callers of `ChatRoom.ask` wait on, by the say they asked with: its
/// answer, a stop held for a turn that has not begun, and the say itself
/// taken back.
final class Asks implements HeldStops {
  Asks(this._view, this._log, this._turns);

  final RoomView _view;
  final RoomLog _log;
  final Turns _turns;

  final _answers = <String, Completer<Answer>>{};
  final _stops = <String, Stop>{};
  var _stopHeld = Completer<void>();

  List<Message> get _thread => _view.chat?.messages ?? const [];

  Future<Answer> awaiting(String sayId) =>
      (_answers[sayId] ??= Completer<Answer>()).future;

  void _answer(String sayId, Answer answer) =>
      _answers.remove(sayId)?.complete(answer);

  /// Nothing will answer [sayId] now: its answer is what the log holds.
  void unanswered(String sayId) =>
      _answer(sayId, Answer(replyTo(_thread, sayId), null));

  /// The turn that wrote [replyId] is over, [end] how: whoever asked with
  /// the say it answered has their answer.
  void turnEnded(String replyId, TurnEnd? end) {
    for (final sayId in [..._answers.keys]) {
      final reply = replyTo(_thread, sayId);
      if (reply?.id == replyId) _answer(sayId, Answer(reply, end));
    }
  }

  /// The round stopped, and what it had not reached is thrown away: every
  /// say nobody is answering any more gets what there is.
  void roundStopped(TurnEnd end) {
    for (final sayId in [..._answers.keys]) {
      final reply = replyTo(_thread, sayId);
      if (reply == null) {
        _answer(sayId, const Answer.none());
      } else if (_turns[reply.id] == null) {
        _answer(sayId, Answer(reply, end));
      }
    }
  }

  /// [say], asked of this idle conversation, taken back before its turn:
  /// written down unread by the model, or its cut-off answer closed as
  /// stopped, so nothing carries it on. The room's copy changes before the
  /// write is awaited, so a turn starting meanwhile follows it.
  Future<void> withdraw(Message say) async {
    final chat = _view.chat;
    if (chat == null || _view.isRunning) return;
    final last = chat.messages.lastOrNull;
    if (chat.unfinished &&
        last != null &&
        replyTo(chat.messages, say.id) == last) {
      _view.updateChat((c) => c.copyWith(unfinished: false, cutOff: false));
      await _log.append([
        ChatRecord.turnEnd(messageId: last.id, reason: TurnEnd.aborted),
      ]);
    } else if (!chat.messages.any((m) => m.id == say.id)) {
      final taken = say.copyWith(retraction: Retraction.beforeItsTurn);
      _view.updateChat((c) => c.copyWith(messages: [...c.messages, taken]));
      await _log.append([
        ...recordsOf([say]),
        RetractRecord(messageId: say.id, retraction: Retraction.beforeItsTurn),
      ]);
    }
  }

  /// Stop the turn answering [sayId] as it begins.
  void holdStop(String sayId, Stop how) {
    _stops[sayId] = how;
    _stopHeld.complete();
    _stopHeld = Completer<void>();
  }

  @override
  bool holds(String sayId) => _stops.containsKey(sayId);

  @override
  Future<void> get next => _stopHeld.future;

  @override
  void drop(String sayId) => _stops.remove(sayId);

  /// The stop held for the say [turn] answers is the turn's, before its
  /// model is asked.
  void stopIfHeld(Turn turn) {
    if (_stops.remove(turn.answers) case final how?) turn.stop(how);
  }

  /// Nobody is left to answer: every wait ends with nothing.
  void close() {
    for (final answer in _answers.values) {
      answer.complete(const Answer.none());
    }
    _answers.clear();
  }
}
