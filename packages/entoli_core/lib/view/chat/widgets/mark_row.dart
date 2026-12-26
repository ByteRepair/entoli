import "package:flutter/material.dart";

import "../../../transcript/transcript.dart" show WorkRow;
import "../../translation.dart";
import "../activity/card.dart";
import "../activity/glyphs.dart";
import "../activity/label.dart";

/// One activity label in the conversation for a change to the chat's tracked
/// work — a goal's mark or a plan's — in the reply's gutter, opening the row's
/// detail. See "Tracked work" in `packages/entoli_core/lib/model/goals.md`.
class MarkRow extends StatelessWidget {
  const MarkRow(this.row, {super.key});

  final WorkRow row;

  @override
  Widget build(BuildContext context) => Padding(
    // The reply's gutter, so the label sits where a reply's labels do.
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
    child: ActivityLabel(
      icon: iconOf(row.glyph),
      text: row.label(context.tr),
      isError: row.isError,
      onTap: () => showActivityCard<void>(
        context,
        (_) => ActivityCard(detail: row.detail(context.tr)),
      ),
    ),
  );
}
