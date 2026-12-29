import "package:flutter/material.dart";

import "../../../transcript/transcript.dart" show CompactionRow;
import "../../translation.dart";
import "../activity/card.dart" show showDetailCard;
import "omada_separator.dart";

/// The bar a compaction leaves where it took over, captioned "Compact
/// Conversation" and opening the summary behind it: a row of its own where
/// the marker covers its message whole (`CompactionRow`), and inside the reply
/// where it cut one (`CompactionBlock`).
class CompactionDivider extends StatelessWidget {
  const CompactionDivider(this.summary, {super.key});

  final String summary;

  @override
  Widget build(BuildContext context) => ConversationSeparator(
    text: CompactionRow.text.said(context.tr),
    onTap: () =>
        showDetailCard(context, CompactionRow.detailOf(summary, context.tr)),
  );
}
