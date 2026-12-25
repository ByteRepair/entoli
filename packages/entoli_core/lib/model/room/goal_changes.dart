import "dart:async";

import "../agent_backend.dart" show GoalEvent;
import "../chat_log.dart";
import "../goal.dart";
import "../models.dart";
import "../work.dart";
import "tracked_work.dart";

/// The conversation's goal, of which the room is the one writer, and `/goal`.
/// Every change is a record after a message; the goal is what the records fold
/// to. See "Goals" in `packages/entoli_core/lib/model/goals.md`.
final class GoalChanges
    extends TrackedWork<ChatGoal, GoalChange, GoalRecord, String> {
  GoalChanges(
    super.view,
    super.log, {
    required super.say,
    required super.note,
    required super.clearsOther,
  });

  @override
  ChatGoal? stateOf(Chat chat) => ChatGoal.of(chat.goals);

  @override
  WorkCommand<ChatGoal, GoalChange, String> commandOf(String arguments) =>
      GoalCommand.parse(arguments);

  @override
  GoalRecord recordOf(
    GoalChange change,
    String afterMessageId,
    String objective, {
    String? reason,
  }) => GoalRecord(
    afterMessageId: afterMessageId,
    change: change,
    objective: objective,
    reason: reason,
  );

  @override
  Chat copyWithRecord(Chat chat, GoalRecord record) =>
      chat.copyWith(goals: [...chat.goals, record.mark]);

  @override
  Future<void> writeAnswered(ChatGoal? goal) => write(GoalChange.answered, (
    detail: ChatGoal.answerOf(goal),
    reason: null,
  ));

  /// A goal stands until it is cleared, met or blocked alike; a plan's Go
  /// ends whatever is standing.
  @override
  Future<void> clear(String reason, {String? after}) {
    final goal = current;
    return goal == null
        ? Future.value()
        : write(GoalChange.cleared, (
            detail: goal.objective,
            reason: reason,
          ), after: after);
  }

  /// A turn's review moved the goal: recorded after the reply [after].
  void moved(GoalEvent event, {required String after}) => unawaited(
    write(event.change, (
      detail: event.objective,
      reason: event.reason,
    ), after: after),
  );
}
