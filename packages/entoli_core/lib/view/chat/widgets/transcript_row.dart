import "package:flutter/material.dart";

import "../../../transcript/transcript.dart";
import "../../translation.dart";
import "goal_mark_row.dart";
import "message_text.dart";
import "omada_separator.dart";
import "spoken_row.dart";

/// The conversation's share of a wide window. Past this a reply is a line of
/// text too long to track back to the start of.
const double readableWidth = 760;

/// One row of a conversation. A message is the host's to draw, [message]
/// being given what it holds; the marks between messages are the same
/// wherever the conversation is shown.
class TranscriptRowView extends StatelessWidget {
  const TranscriptRowView(this.row, {super.key, required this.message});

  final TranscriptRow row;

  final Widget Function(MessageRow row) message;

  @override
  Widget build(BuildContext context) => switch (row) {
    final ModeRow row => ConversationSeparator(text: row.text(context.tr)),
    final GoalRow row => GoalMarkRow(row: row),
    CaptionsRow(:final captions) => SpokenRow(captions: captions),
    CompactionRow(:final summary) => ConversationSeparator(
      text: CompactionRow.text.said(context.tr),
      body: _text(context, summary, isError: false),
    ),
    CompactionFailedRow(:final reason) => ConversationSeparator(
      text: CompactionFailedRow.text.said(context.tr),
      body: _text(context, reason, isError: true),
    ),
    final MessageRow row => message(row),
  };

  Widget _text(BuildContext context, String text, {required bool isError}) =>
      MessageText(
        text: text,
        isError: isError,
        isWaiting: false,
        caret: false,
        onTapLink: (href) => openMarkdownLink(context, href),
      );
}
