import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/goal.dart" show ChatGoal, ChatGoals;
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/plan.dart"
    show ChatPlans, PlanState, sectionsProgress;
import "package:entoli_core/model/room/room_state.dart";
import "package:entoli_core/model/todo.dart" show ChatTodos;
import "package:entoli_core/transcript/turn_driver.dart";

import "../../../app/plan.dart" show planProvider;
import "../../../app/turn_surface.dart";
import "approval_prompts.dart";
import "browser_strip.dart";
import "question_panel.dart";
import "resume_bar.dart";
import "running_strip.dart";
import "todo_strip.dart";
import "waiting_tray.dart";
import "work_strip.dart";

/// Everything a turn puts on screen above whatever is used to answer it. The
/// question panel is [TurnQuestions], beside this rather than in it: the chat
/// page draws it in the composer's place, there being nothing useful to type
/// until it is answered.
class TurnSurface extends StatelessWidget {
  const TurnSurface({
    super.key,
    required this.view,
    required this.notifier,
    required this.onWithdrawn,
  });

  final ChatViewState view;
  final TurnDriver notifier;

  /// Where a say taken back from the turn goes: the composer it was typed in.
  final ValueChanged<Draft> onWithdrawn;

  @override
  Widget build(BuildContext context) {
    final chat = view.chat;
    final surface = TurnSurfaceModel(view);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (surface.resume case (:final startedAt, :final notice))
          ResumeBar(
            startedAt: startedAt,
            onContinue: notifier.resume,
            notice: notice,
          ),
        ApprovalPrompts(
          approvals: surface.approvals.toList(),
          driver: notifier,
        ),
        if (chat != null) BrowserPrompts(chatId: chat.state.id),
        RunningStrip(view: view),
        WaitingTray(
          steering: view.steering,
          queued: view.queued,
          onQueue: notifier.queueSteer,
          onSteer: notifier.steerQueued,
          canSteer: (say) => notifier.steers(say.plainText),
          onWithdraw: (id) async {
            final said = await notifier.withdrawSay(id);
            if (said != null) onWithdrawn(said);
          },
          onRemove: notifier.removeSay,
        ),
        TodoStrip(list: chat?.todos),
        if (chat != null)
          _WorkStrip(
            chatId: chat.state.id,
            goal: chat.goal,
            plan: chat.planState,
            onCommand: notifier.send,
          ),
      ],
    );
  }
}

/// [WorkStrip] with the plan's progress read off `PLAN.md` through the app's
/// [planProvider], which reads again whenever a plan record or a plan write
/// lands.
class _WorkStrip extends ConsumerWidget {
  const _WorkStrip({
    required this.chatId,
    required this.goal,
    required this.plan,
    required this.onCommand,
  });

  final String chatId;
  final ChatGoal? goal;
  final PlanState? plan;
  final ValueChanged<String> onCommand;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sections = ref.watch(planProvider(chatId)).value;
    return WorkStrip(
      goal: goal,
      plan: plan,
      progress: sections == null ? null : sectionsProgress(sections),
      onCommand: onCommand,
    );
  }
}

class TurnQuestions extends StatelessWidget {
  const TurnQuestions({super.key, required this.view, required this.notifier});

  final ChatViewState view;
  final TurnDriver notifier;

  @override
  Widget build(BuildContext context) {
    final asked = TurnSurfaceModel(view).asked;
    if (asked == null) return const SizedBox.shrink();
    return QuestionPanel(
      key: ValueKey(asked.id),
      request: asked,
      onAnswered: (answers) => notifier.answerQuestions(asked.id, answers),
    );
  }
}
