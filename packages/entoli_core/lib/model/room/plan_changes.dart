import "dart:async";

import "../agent_backend.dart" show PlanEvent;
import "../chat_log.dart";
import "../l10n/translation.dart";
import "../models.dart";
import "../plan.dart";
import "../work.dart";
import "tracked_work.dart";
import "turn.dart";

/// The conversation's plan, of which the room is the one writer, and `/plan`.
/// The tasks are `PLAN.md`'s; this is the lifecycle — active, paused, done or
/// cleared — every change a record after a message. See "Plans" in
/// `packages/entoli_core/lib/model/goals.md`.
final class PlanChanges
    extends TrackedWork<PlanState, PlanChange, PlanRecord, String?> {
  PlanChanges(super.view, super.log, {required super.say, required super.note});

  /// The plan underway or ended, but not one the user cleared: a cleared
  /// plan's file is kept, and its commands answer as for none.
  @override
  PlanState? stateOf(Chat chat) => planStateOf(chat.planMarks)?.live;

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

  /// Pausing and clearing land mid-turn too; resuming waits for a running turn
  /// to finish, as `/goal resume` does.
  @override
  Future<void> sent(String arguments) async {
    final command = planCommandOf(arguments);
    final live = current;
    switch (command) {
      case PlanShow():
        await _answer(command, live);
      case PlanPause():
        if (live == null || !live.isActive) return _answer(command, live);
        await write(PlanChange.paused, live.title, reason: workPausedReason);
      case PlanClear():
        if (live == null) return _answer(command, live);
        await write(PlanChange.cleared, live.title);
      case PlanResume():
        // Only a paused plan resumes: an active or finished one is answered.
        if (live == null || !live.isPaused) return _answer(command, live);
        await start(
          command.text,
          tooEarly: englishWords.transcript.waitBeforeResumingPlan,
        );
    }
  }

  /// A plan resumed runs as a participant's turn; the record goes after the
  /// prompt.
  @override
  bool opened(Turn turn, Message prompt, String arguments) {
    switch (planCommandOf(arguments)) {
      case PlanResume():
        if (current case final plan? when plan.isPaused) {
          unawaited(write(PlanChange.resumed, plan.title, after: prompt.id));
        }
      case PlanShow() || PlanPause() || PlanClear():
    }
    return false;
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
    unawaited(write(event.change, title, reason: event.reason, after: after));
  }

  /// Says what a command that changed nothing found.
  Future<void> _answer(PlanCommand command, PlanState? live) => answer(
    command.text,
    () => write(PlanChange.answered, live?.title, reason: planAnswer(live)),
  );
}
