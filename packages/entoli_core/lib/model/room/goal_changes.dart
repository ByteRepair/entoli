import "dart:async";

import "../agent_backend.dart" show GoalEvent;
import "../chat_log.dart";
import "../goal.dart";
import "../l10n/translation.dart";
import "../models.dart";
import "room_command.dart";
import "room_log.dart";
import "room_view.dart";
import "turn.dart";

/// The conversation's goal, which the room is the one writer of, and `/goal`,
/// the command that moves it. Every change is a record after a message, on
/// the log through the room's queue and on the chat on screen at once; the
/// goal itself is never kept beside the log, being what the records fold to.
/// See "Goals" in `packages/entoli_core/lib/model/AGENTS.md`.
final class GoalChanges implements RoomCommand {
  GoalChanges(this._view, this._log, {required this._say, required this._note});

  final RoomView _view;
  final RoomLog _log;

  /// Say [text] to the room, starting the turn that answers it.
  final Future<void> Function(String text) _say;

  /// Write [text] down as a message nobody answers.
  final Future<void> Function(String text) _note;

  /// Setting a goal and resuming one start the work, so both wait for a
  /// running turn to finish. Pausing and clearing are a record alone and land
  /// mid-turn too: the running turn reads the goal at its next stop. A
  /// command that changes nothing still says what it found.
  @override
  Future<void> sent(String arguments) async {
    final chat = _view.chat;
    if (chat == null) return;
    final command = goalCommandOf(arguments);
    final goal = chat.goal;
    switch (command) {
      case GoalShow():
        await _answer(command, goal);
      case GoalPause():
        if (goal == null || !goal.isActive) return _answer(command, goal);
        await _mark(
          GoalChange.paused,
          goal.objective,
          reason: "Paused by you.",
        );
      case GoalClear():
        if (goal == null) return _answer(command, goal);
        await _mark(GoalChange.cleared, goal.objective);
      case GoalResume():
        if (goal == null) return _answer(command, goal);
        await _start(
          command,
          tooEarly: englishWords.transcript.waitBeforeResumingGoal,
        );
      case GoalSet():
        await _start(
          command,
          tooEarly: englishWords.transcript.waitBeforeSettingGoal,
        );
    }
  }

  /// The turn of a goal set or resumed is the work, a participant's like any
  /// other: the record goes after the prompt, and the projection words the
  /// message as the kickoff.
  @override
  bool opened(Turn turn, Message prompt, String arguments) {
    switch (goalCommandOf(arguments)) {
      case GoalSet(:final objective):
        unawaited(_mark(GoalChange.set, objective, after: prompt.id));
      case GoalResume():
        if (_view.chat?.goal case final goal?) {
          unawaited(
            _mark(GoalChange.resumed, goal.objective, after: prompt.id),
          );
        }
      case GoalShow() || GoalPause() || GoalClear():
    }
    return false;
  }

  /// A turn's review moved the goal: recorded after the reply [after].
  void moved(GoalEvent event, {required String after}) => unawaited(
    _mark(event.change, event.objective, reason: event.reason, after: after),
  );

  /// A goal record after [after], or after the last message where none is
  /// named. Completes when the line has landed; the chat on screen has it at
  /// once, so the turn reading the goal next sees it.
  Future<void> _mark(
    GoalChange change,
    String objective, {
    String? reason,
    String? after,
  }) {
    final chat = _view.chat;
    final anchor = after ?? chat?.messages.lastOrNull?.id;
    if (chat == null || anchor == null) return Future.value();
    final record = GoalRecord(
      afterMessageId: anchor,
      change: change,
      objective: objective,
      reason: reason,
    );
    final written = _log.append([record]);
    _view.updateChat(
      (chat) => chat.copyWith(goals: [...chat.goals, record.mark]),
    );
    return written;
  }

  /// A set or a resume is a turn: while one runs it is only too early, which
  /// the status row says.
  Future<void> _start(GoalCommand command, {required String tooEarly}) async {
    if (_view.isRunning) return _view.status(tooEarly);
    await _say(command.text);
  }

  /// Say what a command that changed nothing found, as the row every change
  /// leaves. A record names the message it stands after, and a chat with
  /// nothing said in it has none, so there the command is written down first
  /// — as its own message, which no model is asked to answer.
  Future<void> _answer(GoalCommand command, ChatGoal? goal) async {
    if (_view.chat?.messages.isEmpty ?? false) await _note(command.text);
    await _mark(GoalChange.answered, goalAnswer(goal));
  }
}
