import "package:flutter/material.dart";

import "../../../transcript/transcript.dart";
import "../../translation.dart";
import "../activity/card.dart" show handOffOf;
import "compaction_divider.dart";
import "mark_row.dart";
import "message_text.dart";
import "omada_separator.dart";
import "retry_button.dart";
import "status_spinner.dart";

/// Past this a reply is a line of text too long to track back to the start of.
const double readableWidth = 760;

class TranscriptRowView extends StatelessWidget {
  const TranscriptRowView(this.row, {super.key, required this.message});

  final TranscriptRow row;

  final Widget Function(MessageRow row) message;

  @override
  Widget build(BuildContext context) => switch (row) {
    final ModeRow row => ConversationSeparator(text: row.text(context.tr)),
    // The reply's gutter, which the bubble adds for a label drawn inside one.
    final WorkRow row => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      child: MarkRow(row),
    ),
    final CompactionRow row => CompactionDivider(row.summary),
    CompactionFailedRow(:final reason, :final onRetry) => ConversationSeparator(
      text: CompactionFailedRow.text.said(context.tr),
      isError: true,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ErrorMessageText(reason.said(context.tr)),
          if (onRetry != null)
            RetryButton(onRetry: () => onRetry(handOffOf(context))),
        ],
      ),
    ),
    // In the reply's gutter, where a turn's own spinner would be.
    final CompactingRow row => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: StatusSpinner(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
        line: row.line(context.tr),
      ),
    ),
    final MessageRow row => message(row),
  };
}
