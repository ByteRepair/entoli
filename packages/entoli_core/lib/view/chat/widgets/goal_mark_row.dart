import "package:flutter/material.dart";

import "../../../transcript/transcript.dart" show GoalRow;
import "../../translation.dart";
import "../activity/card.dart";
import "../activity/glyphs.dart";
import "../activity/label.dart";

/// A change to the chat's goal, where the log says it happened: one activity
/// label in the conversation that opens the goal's detail — both the core's
/// ([GoalRow]). Drawn off a `GoalMark`, which `replayTree` keeps from the
/// `goal` records, so a restart draws the same rows. See "Goals" in
/// `packages/entoli_core/lib/model/AGENTS.md`.
class GoalMarkRow extends StatelessWidget {
  const GoalMarkRow({super.key, required this.row});

  final GoalRow row;

  @override
  Widget build(BuildContext context) => Padding(
    // The reply's gutter, so the label sits where a reply's labels do.
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
    child: ActivityLabel(
      icon: iconOf(row.glyph),
      text: row.label(context.tr),
      isError: row.isError,
      onTap: () => openGoalMark(context, row),
    ),
  );
}

/// [row]'s detail, a sheet as every activity's is.
Future<void> openGoalMark(BuildContext context, GoalRow row) =>
    showActivityCard<void>(
      context,
      (_) => ActivityCard(detail: row.detail(context.tr)),
    );
