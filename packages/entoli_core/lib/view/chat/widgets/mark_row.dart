import "package:flutter/material.dart";

import "../../../transcript/transcript.dart" show WorkRow;
import "../../translation.dart";
import "../activity/card.dart";
import "../activity/glyphs.dart";
import "../activity/label.dart";

/// One activity label for a change to the chat's tracked work — a goal's mark
/// or a plan's — opening the row's detail: a label of the reply where it
/// landed in one, and a row of its own (`TranscriptRowView`, which gives it
/// the reply's gutter) where it did not. See "Tracked work" in
/// `packages/entoli_core/lib/model/goals.md`.
class MarkRow extends StatelessWidget {
  const MarkRow(this.row, {super.key});

  final WorkRow row;

  @override
  Widget build(BuildContext context) => ActivityLabel(
    icon: iconOf(row.glyph),
    text: row.label(context.tr),
    isError: row.isError,
    onTap: () => showDetailCard(context, row.detail(context.tr)),
  );
}
