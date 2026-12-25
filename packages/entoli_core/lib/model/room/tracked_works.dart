import "../agent_backend.dart" show GoalEvent, PlanEvent;
import "../work.dart";
import "goal_changes.dart";
import "plan_changes.dart";
import "room_log.dart";
import "room_view.dart";

/// The chat's tracked work as the room runs it: a goal or a plan, one kind at
/// a time. Setting one clears the other, so the newest is the chat's work and
/// what it replaced leaves a row saying so. See "Tracked work" in
/// `packages/entoli_core/lib/model/goals.md`.
final class TrackedWorks {
  TrackedWorks(
    RoomView view,
    RoomLog log, {
    required Future<void> Function(String text) say,
    required Future<void> Function(String text) note,
  }) {
    goal = GoalChanges(
      view,
      log,
      say: say,
      note: note,
      clearsOther: (after) => plan.clear(workReplacedByGoal, after: after),
    );
    plan = PlanChanges(
      view,
      log,
      say: say,
      note: note,
      clearsOther: (after) => goal.clear(workReplacedByPlan, after: after),
    );
  }

  /// The goal's marks, and `/goal`.
  late final GoalChanges goal;

  /// The plan's marks, and `/plan`.
  late final PlanChanges plan;

  /// A turn's review moved the goal: recorded after the reply [after].
  void goalMoved(GoalEvent event, {required String after}) =>
      goal.moved(event, after: after);

  /// A turn's plan tools moved the plan — Go activated it, or its last task
  /// was ticked: recorded after the reply [after].
  void planMoved(PlanEvent event, {required String after}) =>
      plan.moved(event, after: after);
}
