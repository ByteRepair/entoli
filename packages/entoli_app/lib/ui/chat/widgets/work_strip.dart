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
/// plan with its progress and, where both exist, the goal the plan serves. One
/// set of controls, for the layer driving the work — the plan while it is
/// underway or paused, else the goal — so pausing here also keeps the goal's
/// reviewer from driving. See "Goals" in
/// `packages/entoli_core/lib/model/goals.md`.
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
    final tip = [
      if (goal != null)
        [goalHeadline(context.tr, goal), ?goal.reason].join(" · "),
      if (plan != null)
        [planHeadline(context.tr, plan), ?plan.reason].join(" · "),
    ].join("\n");
    final planSteers = plan != null && (plan.isActive || plan.isPaused);
    final ({IconData icon, String tooltip, String command})? toggle = planSteers
        ? (plan.isActive
              ? (
                  icon: Icons.pause,
                  tooltip: context.tr.chat.pauseThePlan,
                  command: const PlanPause().text,
                )
              : (
                  icon: Icons.play_arrow,
                  tooltip: context.tr.chat.resumeThePlan,
                  command: const PlanResume().text,
                ))
        : goal == null
        ? null
        : goal.isActive
        ? (
            icon: Icons.pause,
            tooltip: context.tr.chat.pauseTheGoal,
            command: const GoalPause().text,
          )
        : goal.status != GoalStatus.met
        ? (
            icon: Icons.play_arrow,
            tooltip: context.tr.chat.resumeTheGoal,
            command: const GoalResume().text,
          )
        : null;
    final clearsPlan = plan != null && (planSteers || goal == null);
    return Tooltip(
      message: tip,
      child: StripSurface(
        padding: const EdgeInsets.only(left: 12, top: 2, bottom: 2),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (plan != null)
                    _WorkLine(
                      glyph: planGlyph(plan.status),
                      colour: switch (plan.status) {
                        PlanStatus.active || PlanStatus.done => scheme.primary,
                        PlanStatus.paused ||
                        PlanStatus.cleared => scheme.onSurfaceVariant,
                      },
                      label: planStatusLabel(plan.status).said(context.tr),
                      text: [
                        plan.title ?? context.tr.transcript.plan,
                        if (progress case (final done, final total))
                          context.tr.transcript.doneOfTotalTasksDone(
                            done: done,
                            total: total,
                          ),
                      ].join(" · "),
                    ),
                  if (goal != null)
                    _WorkLine(
                      glyph: goalGlyph(goal.status),
                      colour: switch (goal.status) {
                        GoalStatus.active || GoalStatus.met => scheme.primary,
                        GoalStatus.paused => scheme.onSurfaceVariant,
                        GoalStatus.blocked => scheme.error,
                      },
                      label: goalStatusLabel(goal.status).said(context.tr),
                      text: goal.objective,
                    ),
                ],
              ),
            ),
            if (toggle case final t?)
              ActionIcon(
                icon: t.icon,
                tooltip: t.tooltip,
                onPressed: () => onCommand(t.command),
              ),
            ActionIcon(
              icon: Icons.close,
              tooltip: clearsPlan
                  ? context.tr.chat.clearThePlan
                  : context.tr.chat.clearTheGoal,
              onPressed: () => onCommand(
                clearsPlan ? const PlanClear().text : const GoalClear().text,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One line of the work strip: a glyph, the state its layer stands in, and
/// what it is about.
class _WorkLine extends StatelessWidget {
  const _WorkLine({
    required this.glyph,
    required this.colour,
    required this.label,
    required this.text,
  });

  final TranscriptGlyph glyph;
  final Color colour;
  final String label;
  final String text;

  @override
  Widget build(BuildContext context) {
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
