import "package:flutter/material.dart";

import "../../../transcript/activity.dart";
import "../widgets/code_style.dart" show codeBlockDecoration, codeBlockStyle;
import "../widgets/markdown_link.dart" show openMarkdownLink;
import "../widgets/message_text.dart" show MarkdownMessageText, caretText;

/// One section's body, drawn the way its kind asks: prose as the chat's
/// markdown, output in the code block, plain text in the body style. The one
/// place a [DetailBody] becomes a widget, so a new kind is a compile error
/// until it has a drawing.
class DetailBodyView extends StatelessWidget {
  const DetailBodyView(
    this.body, {
    super.key,
    this.isError = false,
    this.caret = false,
  });

  final DetailBody body;

  /// Draws the text in the error colour.
  final bool isError;

  /// Ends the text with a caret: the last section of a live detail.
  final bool caret;

  @override
  Widget build(BuildContext context) => switch (body) {
    DetailProse(:final text) => MarkdownMessageText(
      text,
      onTapLink: (href) => openMarkdownLink(context, href),
    ),
    DetailOutput(:final text) => _block(context, text),
    DetailText(:final text) => _plain(context, text),
  };

  Widget _plain(BuildContext context, String text) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodyMedium?.copyWith(
      color: isError ? theme.colorScheme.error : null,
      height: 1.5,
    );
    if (!caret) return Text(text, style: style);
    return caretText(text, style, color: theme.colorScheme.primary);
  }

  Widget _block(BuildContext context, String text) {
    final theme = Theme.of(context);
    final style = codeBlockStyle(
      theme,
    ).copyWith(color: isError ? theme.colorScheme.error : null);
    // The newline output ends on would draw as a blank line under it.
    final shown = text.trimRight();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: codeBlockDecoration(theme),
      child: caret
          ? caretText(shown, style, color: theme.colorScheme.primary)
          : Text(shown, style: style),
    );
  }
}
