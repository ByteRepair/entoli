import "package:flutter/material.dart";

import "../../../transcript/transcript.dart";
import "../../translation.dart";
import "../activity/card.dart" show ActivityCard, handOffOf, showActivityCard;
import "mark_row.dart";
import "message_text.dart";
import "omada_separator.dart";
import "retry_button.dart";

/// Past this a reply is a line of text too long to track back to the start of.
const double readableWidth = 760;

class TranscriptRowView extends StatelessWidget {
  const TranscriptRowView(this.row, {super.key, required this.message});

  final TranscriptRow row;

  final Widget Function(MessageRow row) message;

  @override
  Widget build(BuildContext context) => switch (row) {
    final ModeRow row => ConversationSeparator(text: row.text(context.tr)),
    final WorkRow row => MarkRow(row),
    final CompactionRow row => ConversationSeparator(
      text: CompactionRow.text.said(context.tr),
      onTap: () => showActivityCard<void>(
        context,
        (_) => ActivityCard(detail: row.detail(context.tr)),
      ),
    ),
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
    final MessageRow row => message(row),
  };
}
