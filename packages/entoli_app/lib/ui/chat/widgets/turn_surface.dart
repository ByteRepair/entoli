import "package:flutter/material.dart";
import "package:entoli_core/model/goal.dart" show ChatGoals;
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/room/room_state.dart";
import "package:entoli_core/model/todo.dart" show ChatTodos;
import "package:entoli_core/transcript/turn_driver.dart";

import "../../../app/approvals.dart";
import "../../../app/turn_surface.dart";
import "approval_banner.dart";
import "browser_strip.dart";
import "goal_strip.dart";
import "question_panel.dart";
import "resume_bar.dart";
import "running_strip.dart";
import "steer_strip.dart";
import "todo_strip.dart";

/// Everything a running turn puts on screen above whatever is used to answer
/// it, what waits on the user nearest the composer: the chat's goal, the task
/// list, the says the turn has not read, what is running, what the browser
/// needs, the calls waiting to be approved, and the offer to carry on an
/// interrupted turn.
///
/// The question panel is [TurnQuestions], beside this rather than in it: the
/// chat page draws it in the composer's place, there being nothing useful to
/// type until it is answered.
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
        GoalStrip(goal: chat?.goal, onCommand: notifier.send),
        TodoStrip(list: chat?.todos),
        SteerStrip(
          steering: view.steering,
          onQueue: notifier.queueSteer,
          onWithdraw: (id) async {
            final said = await notifier.withdrawSteer(id);
            if (said != null) onWithdrawn(said);
          },
        ),
        RunningStrip(view: view),
        if (chat != null) BrowserPrompts(chatId: chat.state.id),
        for (final approval in surface.approvals) _banner(approval),
        if (surface.resume case (:final startedAt, :final notice))
          ResumeBar(
            startedAt: startedAt,
            onContinue: notifier.resume,
            notice: notice,
          ),
      ],
    );
  }

  Widget _banner(ToolApproval approval) {
    final offered = approvalAnswers(notifier, approval);
    void answer(ApprovalResponse response) =>
        notifier.answer(approval, response);
    VoidCallback? on(ApprovalResponse response) =>
        offered.contains(response) ? () => answer(response) : null;
    return ApprovalBanner(
      approval: approval,
      onAllow: on(ApprovalResponse.allow),
      onDeny: () => answer(ApprovalResponse.deny),
      onAlwaysAllowChat: on(ApprovalResponse.alwaysAllowChat),
      onAlwaysAllowProject: on(ApprovalResponse.alwaysAllowProject),
    );
  }
}

/// What the turn is waiting to be told.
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
