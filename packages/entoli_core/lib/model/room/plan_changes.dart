import "dart:async";

import "../agent_backend.dart" show PlanEvent;
import "../chat_log.dart";
import "../models.dart";
import "../plan.dart";
import "../work.dart";
import "tracked_work.dart";

/// The conversation's plan, of which the room is the one writer, and `/plan`.
/// The tasks are `PLAN.md`'s; this is the lifecycle — active, paused, done or
/// cleared — every change a record after a message. See "Plans" in
/// `packages/entoli_core/lib/model/goals.md`.
final class PlanChanges
    extends TrackedWork<PlanState, PlanChange, PlanRecord, String?> {
  PlanChanges(
    super.view,
    super.log, {
    required super.say,
    required super.note,
    required super.clearsOther,
  });

  /// The plan underway or ended, but not one the user cleared: a cleared
  /// plan's file is kept, and its commands answer as for none.
  @override
  PlanState? stateOf(Chat chat) => PlanState.of(chat.planMarks)?.live;

  @override
  WorkCommand<PlanState, PlanChange, String?> commandOf(String arguments) =>
      PlanCommand.parse(arguments);

  @override
  PlanRecord recordOf(
    PlanChange change,
    String afterMessageId,
    String? title, {
    String? reason,
  }) => PlanRecord(
    afterMessageId: afterMessageId,
    change: change,
    title: title,
    reason: reason,
  );

  @override
  Chat copyWithRecord(Chat chat, PlanRecord record) =>
      chat.copyWith(planMarks: [...chat.planMarks, record.mark]);

  @override
  Future<void> writeAnswered(PlanState? live) => write(PlanChange.answered, (
    detail: live?.title,
    reason: PlanState.answerOf(live),
  ));

  /// A plan stands until it is cleared, done included; a goal's set ends
  /// whatever is standing.
  @override
  Future<void> clear(String reason, {String? after}) {
    final plan = current;
    return plan == null
        ? Future.value()
        : write(PlanChange.cleared, (
            detail: plan.title,
            reason: reason,
          ), after: after);
  }

  /// A turn moved the plan — Go activated it, or its last task was ticked:
  /// recorded after the reply [after]. Activation takes the event's own title
  /// so a new untitled plan does not inherit the old one's; the rest take the
  /// live plan's, since their events name only the change.
  void moved(PlanEvent event, {required String after}) {
    final live = current;
    if (event.change != PlanChange.activated && live == null) return;
    final title = event.change == PlanChange.activated
        ? event.title
        : live?.title;
    unawaited(
      write(event.change, (detail: title, reason: event.reason), after: after),
    );
  }
}
