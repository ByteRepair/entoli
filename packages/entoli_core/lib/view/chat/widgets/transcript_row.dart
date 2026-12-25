import "package:flutter/material.dart";

import "../../../transcript/transcript.dart";
import "../../../transcript/activity.dart" show ActivityDetail, TranscriptGlyph;
import "../../translation.dart";
import "mark_row.dart";
import "markdown_link.dart" show openMarkdownLink;
import "message_text.dart";
import "omada_separator.dart";

/// A row's mark on screen, its detail built only when opened.
Widget _markRow(
  BuildContext context, {
  required TranscriptGlyph glyph,
  required String label,
  required bool isError,
  required ActivityDetail Function() detail,
}) => MarkRow(
  glyph: glyph,
  label: label,
  isError: isError,
  onTap: () => openMarkDetail(context, detail()),
);

/// Past this a reply is a line of text too long to track back to the start of.
const double readableWidth = 760;

class TranscriptRowView extends StatelessWidget {
  const TranscriptRowView(this.row, {super.key, required this.message});

  final TranscriptRow row;

  final Widget Function(MessageRow row) message;

  @override
  Widget build(BuildContext context) => switch (row) {
    final ModeRow row => ConversationSeparator(text: row.text(context.tr)),
    final GoalRow row => _markRow(
      context,
      glyph: row.glyph,
      label: row.label(context.tr),
      isError: row.isError,
      detail: () => row.detail(context.tr),
    ),
    final PlanRow row => _markRow(
      context,
      glyph: row.glyph,
      label: row.label(context.tr),
      isError: row.isError,
      detail: () => row.detail(context.tr),
    ),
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
