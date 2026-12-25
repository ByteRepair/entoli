import "package:flutter/material.dart";
import "package:entoli_core/transcript/activity.dart" show TranscriptGlyph;
import "package:entoli_core/transcript/transcript.dart"
    show goalGlyph, planGlyph;
import "package:entoli_core/model/goal.dart";
import "package:entoli_core/model/plan.dart";
import "package:entoli_core/view/widgets/action_icon.dart";
import "package:entoli_core/view/chat/activity/glyphs.dart";
import "package:entoli_core/view/translation.dart";

import "../../../core/l10n/translation.dart";
import "strip_surface.dart";

/// The chat's tracked work, one row above the composer while there is any: the
/// plan, or the goal where there is none — a chat holds one kind at a time.
/// The controls are that work's own: pause or resume, and clear. See "Tracked
/// work" in `packages/entoli_core/lib/model/goals.md`.
class WorkStrip extends StatelessWidget {
  const WorkStrip({
    super.key,
    required this.goal,
    required this.plan,
    required this.progress,
    required this.onCommand,
  });

  final ChatGoal? goal;

  /// The plan's state; a cleared plan draws nothing, its file kept.
  final PlanState? plan;

  /// The plan's done and total tasks; null where none can be counted.
  final (int done, int total)? progress;

  /// Sends `/goal <verb>` or `/plan <verb>` the way the composer would.
  final ValueChanged<String> onCommand;

  @override
  Widget build(BuildContext context) {
    final plan = this.plan?.live;
    final goal = this.goal;
    if (plan == null && goal == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;

    final String tip;
    final Widget line;
    final ({IconData icon, String tooltip, String command})? toggle;
    final String clearTip;
    final String clearCommand;
    if (plan != null) {
      tip = [plan.headline(context.tr), ?plan.reason].join(" · ");
      line = _line(
        context,
        glyph: planGlyph(plan.status),
        colour: plan.isActive || plan.status == PlanStatus.done
            ? scheme.primary
            : scheme.onSurfaceVariant,
        label: plan.status.label.said(context.tr),
        text: [
          plan.title ?? context.tr.transcript.plan,
          if (progress case (final done, final total))
            context.tr.transcript.doneOfTotalTasksDone(
              done: done,
              total: total,
            ),
        ].join(" · "),
      );
      final steers = plan.isActive || plan.isPaused;
      toggle = !steers
          ? null
          : (
              icon: plan.isActive ? Icons.pause : Icons.play_arrow,
              tooltip: plan.isActive
                  ? context.tr.chat.pauseThePlan
                  : context.tr.chat.resumeThePlan,
              command: plan.isActive
                  ? const PlanPause().text
                  : const PlanResume().text,
            );
      clearTip = context.tr.chat.clearThePlan;
      clearCommand = const PlanClear().text;
    } else {
      final goal = this.goal!;
      tip = [goal.headline(context.tr), ?goal.reason].join(" · ");
      line = _line(
        context,
        glyph: goalGlyph(goal.status),
        colour: switch (goal.status) {
          GoalStatus.active || GoalStatus.met => scheme.primary,
          GoalStatus.paused => scheme.onSurfaceVariant,
          GoalStatus.blocked => scheme.error,
        },
        label: goal.status.label.said(context.tr),
        text: goal.objective,
      );
      toggle = goal.status == GoalStatus.met
          ? null
          : (
              icon: goal.isActive ? Icons.pause : Icons.play_arrow,
              tooltip: goal.isActive
                  ? context.tr.chat.pauseTheGoal
                  : context.tr.chat.resumeTheGoal,
              command: goal.isActive
                  ? const GoalPause().text
                  : const GoalResume().text,
            );
      clearTip = context.tr.chat.clearTheGoal;
      clearCommand = const GoalClear().text;
    }

    return Tooltip(
      message: tip,
      child: StripSurface(
        padding: const EdgeInsets.only(left: 12, top: 2, bottom: 2),
        child: Row(
          children: [
            Expanded(child: line),
            if (toggle case final t?)
              ActionIcon(
                icon: t.icon,
                tooltip: t.tooltip,
                onPressed: () => onCommand(t.command),
              ),
            ActionIcon(
              icon: Icons.close,
              tooltip: clearTip,
              onPressed: () => onCommand(clearCommand),
            ),
          ],
        ),
      ),
    );
  }

  /// One line of the work strip: a glyph, the state the work stands in, and
  /// what it is about.
  Widget _line(
    BuildContext context, {
    required TranscriptGlyph glyph,
    required Color colour,
    required String label,
    required String text,
  }) {
    final theme = Theme.of(context);
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Row(
      children: [
        Icon(iconOf(glyph), size: 16, color: colour),
        const SizedBox(width: 8),
        Expanded(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(text: "$label  ", style: quiet),
                TextSpan(text: text, style: theme.textTheme.bodyMedium),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}
