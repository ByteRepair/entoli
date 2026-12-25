import "package:flutter/material.dart";

import "../../../transcript/transcript.dart" show PlanRow;
import "../../translation.dart";
import "../activity/card.dart";
import "../activity/glyphs.dart";
import "../activity/label.dart";

/// A change to the chat's plan, where the log says it happened: one activity
/// label in the conversation that opens the plan's detail ([PlanRow]). Drawn
/// off a `PlanMark`, which `replayTree` keeps from the `plan` records. See
/// "Goals" in `packages/entoli_core/lib/model/goals.md`.
class PlanMarkRow extends StatelessWidget {
  const PlanMarkRow({super.key, required this.row});

  final PlanRow row;

  @override
  Widget build(BuildContext context) => Padding(
    // The reply's gutter, so the label sits where a reply's labels do.
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
    child: ActivityLabel(
      icon: iconOf(row.glyph),
      text: row.label(context.tr),
      isError: row.isError,
      onTap: () => openPlanMark(context, row),
    ),
  );
}

Future<void> openPlanMark(BuildContext context, PlanRow row) =>
    showActivityCard<void>(
      context,
      (_) => ActivityCard(detail: row.detail(context.tr)),
    );
