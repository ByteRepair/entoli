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
    if (plan != null) {
      return _strip(context, _WorkRow.plan(context, plan, progress));
    }
    if (goal case final goal?) {
      return _strip(context, _WorkRow.goal(context, goal));
    }
    return const SizedBox.shrink();
  }

  /// The strip around one kind's [row]: the surface, its line, its controls.
  Widget _strip(BuildContext context, _WorkRow row) => Tooltip(
    message: row.tip,
    child: StripSurface(
      padding: const EdgeInsets.only(left: 12, top: 2, bottom: 2),
      child: Row(
        children: [
          Expanded(child: row.line(context)),
          if (row.toggle case final toggle?)
            ActionIcon(
              icon: toggle.icon,
              tooltip: toggle.tooltip,
              onPressed: () => onCommand(toggle.command),
            ),
          ActionIcon(
            icon: Icons.close,
            tooltip: row.clear.tooltip,
            onPressed: () => onCommand(row.clear.command),
          ),
        ],
      ),
    ),
  );
}

/// One kind of tracked work as the strip draws it: the glyph, colour and words
/// of the state it stands in, and the controls it offers.
class _WorkRow {
  const _WorkRow({
    required this.glyph,
    required this.colour,
    required this.label,
    required this.text,
    required this.tip,
    required this.toggle,
    required this.clear,
  });

  /// The plan's row: its state, its title and how far its tasks have got.
  factory _WorkRow.plan(
    BuildContext context,
    PlanState plan,
    (int done, int total)? progress,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final steers = plan.isActive || plan.isPaused;
    return _WorkRow(
      glyph: planGlyph(plan.status),
      colour: plan.isActive || plan.status == PlanStatus.done
          ? scheme.primary
          : scheme.onSurfaceVariant,
      label: plan.status.label.said(context.tr),
      text: [
        plan.title ?? context.tr.transcript.plan,
        if (progress case (final done, final total))
          context.tr.transcript.doneOfTotalTasksDone(done: done, total: total),
      ].join(" · "),
      tip: [plan.headline(context.tr), ?plan.reason].join(" · "),
      toggle: !steers
          ? null
          : (
              icon: plan.isActive ? Icons.pause : Icons.play_arrow,
              tooltip: plan.isActive
                  ? context.tr.chat.pauseThePlan
                  : context.tr.chat.resumeThePlan,
              command: plan.isActive
                  ? const PlanPause().text
                  : const PlanResume().text,
            ),
      clear: (
        tooltip: context.tr.chat.clearThePlan,
        command: const PlanClear().text,
      ),
    );
  }

  /// The goal's row: its status and objective.
  factory _WorkRow.goal(BuildContext context, ChatGoal goal) {
    final scheme = Theme.of(context).colorScheme;
    return _WorkRow(
      glyph: goalGlyph(goal.status),
      colour: switch (goal.status) {
        GoalStatus.active || GoalStatus.met => scheme.primary,
        GoalStatus.paused => scheme.onSurfaceVariant,
        GoalStatus.blocked => scheme.error,
      },
      label: goal.status.label.said(context.tr),
      text: goal.objective,
      tip: [goal.headline(context.tr), ?goal.reason].join(" · "),
      toggle: goal.status == GoalStatus.met
          ? null
          : (
              icon: goal.isActive ? Icons.pause : Icons.play_arrow,
              tooltip: goal.isActive
                  ? context.tr.chat.pauseTheGoal
                  : context.tr.chat.resumeTheGoal,
              command: goal.isActive
                  ? const GoalPause().text
                  : const GoalResume().text,
            ),
      clear: (
        tooltip: context.tr.chat.clearTheGoal,
        command: const GoalClear().text,
      ),
    );
  }

  final TranscriptGlyph glyph;
  final Color colour;

  /// The state it stands in, "Plan paused".
  final String label;

  /// What it is about: the plan's title and progress, the goal's objective.
  final String text;

  /// What the whole strip says on hover: its state and why it stands there.
  final String tip;

  /// Pause or resume, where the work has one.
  final ({IconData icon, String tooltip, String command})? toggle;

  final ({String tooltip, String command}) clear;

  /// The row's line: a glyph, the state the work stands in, and what it is
  /// about.
  Widget line(BuildContext context) {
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
