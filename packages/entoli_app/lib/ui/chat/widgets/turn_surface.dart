import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/goal.dart" show ChatGoals;
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/plan.dart" show ChatPlans;
import "package:entoli_core/model/room/room_state.dart";
import "package:entoli_core/model/todo.dart" show ChatTodos;
import "package:entoli_core/transcript/host.dart" show transcriptHostProvider;
import "package:entoli_core/transcript/turn_driver.dart";

import "../../../app/turn_surface.dart";
import "approval_prompts.dart";
import "browser_strip.dart";
import "question_panel.dart";
import "read_aloud_bar.dart";
import "resume_bar.dart";
import "running_strip.dart";
import "todo_strip.dart";
import "waiting_tray.dart";
import "work_strip.dart";

/// Which of the strips above the composer has its body unfolded.
enum _Strip { waiting, todo }

/// Everything a turn puts on screen above whatever is used to answer it. The
/// question panel is [TurnQuestions], beside this rather than in it: the chat
/// page draws it in the composer's place, there being nothing useful to type
/// until it is answered.
///
/// At most one of the strips whose bodies unfold in place is open at a time,
/// and the soft keyboard folds whichever is open to its header: [keyboardUp] is
/// read above the `Scaffold`, which removes the bottom inset from what it lays
/// out. It stays folded when the keyboard goes away; opening it again is the
/// reader's to do.
class TurnSurface extends StatefulWidget {
  const TurnSurface({
    super.key,
    required this.view,
    required this.notifier,
    required this.onWithdrawn,
    required this.keyboardUp,
  });

  final ChatViewState view;
  final TurnDriver notifier;

  /// Where a say taken back from the turn goes: the composer it was typed in.
  final ValueChanged<Draft> onWithdrawn;

  /// Whether the soft keyboard is revealed.
  final bool keyboardUp;

  @override
  State<TurnSurface> createState() => _TurnSurfaceState();
}

class _TurnSurfaceState extends State<TurnSurface> {
  late _Strip? _open = widget.keyboardUp ? null : _Strip.waiting;

  @override
  void didUpdateWidget(TurnSurface old) {
    super.didUpdateWidget(old);
    if (widget.view.chat?.state.id != old.view.chat?.state.id) {
      _open = widget.keyboardUp ? null : _Strip.waiting;
    } else if (widget.keyboardUp && !old.keyboardUp) {
      _open = null;
    } else if (_open == _Strip.todo &&
        (widget.view.chat?.todos?.isEmpty ?? true)) {
      // The list it named went.
      _open = null;
    }
  }

  void _toggle(_Strip strip) =>
      setState(() => _open = _open == strip ? null : strip);

  @override
  Widget build(BuildContext context) {
    final view = widget.view;
    final notifier = widget.notifier;
    final chat = view.chat;
    final surface = TurnSurfaceModel(view);
    final todos = chat?.todos;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (surface.resume case (:final startedAt, :final notice))
          ResumeBar(
            startedAt: startedAt,
            onContinue: notifier.resume,
            notice: notice,
          ),
        // Under the offer to carry on: what the message speaks is its own
        // strip, up whichever turn is running.
        const ReadAloudBar(),
        ApprovalPrompts(
          approvals: surface.approvals.toList(),
          driver: notifier,
        ),
        if (chat != null) BrowserPrompts(chatId: chat.state.id),
        RunningStrip(view: view),
        WaitingTray(
          steering: view.steering,
          queued: view.queued,
          open: _open == _Strip.waiting,
          onToggle: () => _toggle(_Strip.waiting),
          onQueue: notifier.queueSteer,
          onSteer: notifier.steerQueued,
          onSteerNow: notifier.steerNow,
          canSteer: (say) => notifier.steers(say.plainText),
          // Read now is not offered while the turn is waiting on the user —
          // for an answer, or on an approval banner — since what it is
          // blocked on is then the user's to answer, not the step's to cut.
          canSteerNow: (_) =>
              view.roomPhase == RoomPhase.agentSpeaking &&
              surface.approvals.isEmpty,
          canEdit: notifier.waitingEditable,
          onWithdraw: (id) async {
            final said = await notifier.withdrawSay(id);
            if (said != null) widget.onWithdrawn(said);
          },
          onRemove: notifier.removeSay,
        ),
        TodoStrip(
          list: todos,
          open: _open == _Strip.todo,
          onToggle: () => _toggle(_Strip.todo),
        ),
        if (chat != null) _WorkStrip(chat: chat, onCommand: notifier.send),
      ],
    );
  }
}

/// [WorkStrip] with the plan's progress read off `PLAN.md` through the app's
/// [planProvider], which reads again whenever a plan write or record lands.
class _WorkStrip extends ConsumerWidget {
  const _WorkStrip({required this.chat, required this.onCommand});

  final Chat chat;
  final ValueChanged<String> onCommand;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final document = ref
        .watch(ref.read(transcriptHostProvider).plan(chat.state.id))
        .value;
    return WorkStrip(
      goal: chat.goal,
      plan: chat.planState,
      progress: document?.progress,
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
