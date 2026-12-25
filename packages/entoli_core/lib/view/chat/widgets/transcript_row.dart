import "package:flutter/material.dart";

import "../../../transcript/transcript.dart";
import "../../translation.dart";
import "goal_mark_row.dart";
import "markdown_link.dart" show openMarkdownLink;
import "message_text.dart";
import "omada_separator.dart";
import "plan_mark_row.dart";

/// Past this a reply is a line of text too long to track back to the start of.
const double readableWidth = 760;

class TranscriptRowView extends StatelessWidget {
  const TranscriptRowView(this.row, {super.key, required this.message});

  final TranscriptRow row;

  final Widget Function(MessageRow row) message;

  @override
  Widget build(BuildContext context) => switch (row) {
    final ModeRow row => ConversationSeparator(text: row.text(context.tr)),
    final GoalRow row => GoalMarkRow(row: row),
    final PlanRow row => PlanMarkRow(row: row),
    CompactionRow(:final summary) => ConversationSeparator(
      text: CompactionRow.text.said(context.tr),
      body: MarkdownMessageText(
        summary,
        onTapLink: (href) => openMarkdownLink(context, href),
      ),
    ),
    CompactionFailedRow(:final reason) => ConversationSeparator(
      text: CompactionFailedRow.text.said(context.tr),
      body: ErrorMessageText(reason),
    ),
    final MessageRow row => message(row),
  };
}
