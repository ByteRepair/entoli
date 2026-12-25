import "package:flutter/material.dart";

import "../../../transcript/activity.dart" show ActivityDetail, TranscriptGlyph;
import "../activity/card.dart";
import "../activity/glyphs.dart";
import "../activity/label.dart";

/// One activity label in the conversation for a change to the chat's tracked
/// work — a goal's mark or a plan's — in the reply's gutter, opening the row's
/// [ActivityDetail]. See "Goals" in
/// `packages/entoli_core/lib/model/goals.md`.
class MarkRow extends StatelessWidget {
  const MarkRow({
    super.key,
    required this.glyph,
    required this.label,
    required this.isError,
    required this.onTap,
  });

  final TranscriptGlyph glyph;
  final String label;
  final bool isError;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    // The reply's gutter, so the label sits where a reply's labels do.
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
    child: ActivityLabel(
      icon: iconOf(glyph),
      text: label,
      isError: isError,
      onTap: onTap,
    ),
  );
}

/// Opens [detail] in the drawer a mark's label hands it to.
Future<void> openMarkDetail(BuildContext context, ActivityDetail detail) =>
    showActivityCard<void>(context, (_) => ActivityCard(detail: detail));
