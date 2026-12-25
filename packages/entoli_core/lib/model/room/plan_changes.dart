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
/// cleared — every change a record after a message. See "Goals" in
/// `packages/entoli_core/lib/model/goals.md`.
final class PlanChanges
    extends TrackedWork<PlanState, PlanChange, PlanMark, String?> {
  PlanChanges(super.view, super.log, {required super.say, required super.note});

  @override
  Iterable<PlanMark> marksOf(Chat chat) => chat.planMarks;

  @override
  PlanState? fold(Iterable<PlanMark> marks) => planStateOf(marks);

  @override
  PlanMark markOf(
    PlanChange change,
    String afterMessageId,
    String? title, {
    String? reason,
  }) => PlanMark(
    afterMessageId: afterMessageId,
    change: change,
    title: title,
    reason: reason,
  );

  @override
  ChatRecord recordOf(PlanMark mark) => ChatRecord.plan(
    afterMessageId: mark.afterMessageId,
    change: mark.change,
    title: mark.title,
    reason: mark.reason,
  );

  @override
  Chat copyWithMark(Chat chat, PlanMark mark) =>
      chat.copyWith(planMarks: [...chat.planMarks, mark]);

  /// The plan underway or ended, but not one the user cleared: a cleared
  /// plan's file is kept, and its commands answer as for none.
  PlanState? get _live => current?.live;

  /// Pausing and clearing land mid-turn too; resuming waits for a running turn
  /// to finish, as `/goal resume` does.
  @override
  Future<void> sent(String arguments) async {
    final chat = view.chat;
    if (chat == null) return;
    final command = planCommandOf(arguments);
    final live = _live;
    switch (command) {
      case PlanShow():
        await _answer(command);
      case PlanPause():
        if (live == null || !live.isActive) return _answer(command);
        await write(PlanChange.paused, live.title, reason: workPausedReason);
      case PlanClear():
        if (live == null) return _answer(command);
        await write(PlanChange.cleared, live.title);
      case PlanResume():
        if (live == null) return _answer(command);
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
        if (_live case final plan?) {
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
    final live = _live;
    if (event.change != PlanChange.activated && live == null) return;
    final title = event.change == PlanChange.activated
        ? event.title
        : event.title ?? live?.title;
    unawaited(write(event.change, title, reason: event.reason, after: after));
  }

  /// Says what a command that changed nothing found.
  Future<void> _answer(PlanCommand command) => answer(
    command.text,
    () => write(PlanChange.answered, _live?.title, reason: planAnswer(current)),
  );
}
