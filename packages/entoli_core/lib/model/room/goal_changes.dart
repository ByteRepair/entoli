import "dart:async";

import "../agent_backend.dart" show GoalEvent;
import "../chat_log.dart";
import "../goal.dart";
import "../l10n/translation.dart";
import "../models.dart";
import "../work.dart";
import "tracked_work.dart";
import "turn.dart";

/// The conversation's goal, of which the room is the one writer, and `/goal`.
/// Every change is a record after a message; the goal is what the records fold
/// to. See "Goals" in `packages/entoli_core/lib/model/goals.md`.
final class GoalChanges
    extends TrackedWork<ChatGoal, GoalChange, GoalMark, String> {
  GoalChanges(super.view, super.log, {required super.say, required super.note});

  @override
  Iterable<GoalMark> marksOf(Chat chat) => chat.goals;

  @override
  ChatGoal? fold(Iterable<GoalMark> marks) => goalOf(marks);

  @override
  GoalMark markOf(
    GoalChange change,
    String afterMessageId,
    String objective, {
    String? reason,
  }) => GoalMark(
    afterMessageId: afterMessageId,
    change: change,
    objective: objective,
    reason: reason,
  );

  @override
  ChatRecord recordOf(GoalMark mark) => ChatRecord.goal(
    afterMessageId: mark.afterMessageId,
    change: mark.change,
    objective: mark.objective,
    reason: mark.reason,
  );

  @override
  Chat copyWithMark(Chat chat, GoalMark mark) =>
      chat.copyWith(goals: [...chat.goals, mark]);

  /// Setting or resuming waits for a running turn to finish; pausing and
  /// clearing are records that land mid-turn too.
  @override
  Future<void> sent(String arguments) async {
    final chat = view.chat;
    if (chat == null) return;
    final command = goalCommandOf(arguments);
    final goal = current;
    switch (command) {
      case GoalShow():
        await _answer(command, goal);
      case GoalPause():
        if (goal == null || !goal.isActive) return _answer(command, goal);
        await write(
          GoalChange.paused,
          goal.objective,
          reason: workPausedReason,
        );
      case GoalClear():
        if (goal == null) return _answer(command, goal);
        await write(GoalChange.cleared, goal.objective);
      case GoalResume():
        if (goal == null) return _answer(command, goal);
        await start(
          command.text,
          tooEarly: englishWords.transcript.waitBeforeResumingGoal,
        );
      case GoalSet():
        await start(
          command.text,
          tooEarly: englishWords.transcript.waitBeforeSettingGoal,
        );
    }
  }

  /// A goal set or resumed runs as a participant's turn; the record goes after
  /// the prompt.
  @override
  bool opened(Turn turn, Message prompt, String arguments) {
    switch (goalCommandOf(arguments)) {
      case GoalSet(:final objective):
        unawaited(write(GoalChange.set, objective, after: prompt.id));
      case GoalResume():
        if (current case final goal?) {
          unawaited(
            write(GoalChange.resumed, goal.objective, after: prompt.id),
          );
        }
      case GoalShow() || GoalPause() || GoalClear():
    }
    return false;
  }

  /// A turn's review moved the goal: recorded after the reply [after].
  void moved(GoalEvent event, {required String after}) => unawaited(
    write(event.change, event.objective, reason: event.reason, after: after),
  );

  /// Says what a command that changed nothing found.
  Future<void> _answer(GoalCommand command, ChatGoal? goal) =>
      answer(command.text, () => write(GoalChange.answered, goalAnswer(goal)));
}
