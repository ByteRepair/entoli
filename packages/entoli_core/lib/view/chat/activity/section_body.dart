import "package:flutter/material.dart";

import "../../../transcript/activity.dart";
import "../widgets/code_style.dart" show codeBlockDecoration, codeBlockStyle;
import "../widgets/markdown_link.dart" show openMarkdownLink;
import "../widgets/message_text.dart" show MarkdownMessageText, caretText;
import "../widgets/reply_style.dart" show replyProseStyle;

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

  /// Draws the text in the error colour. Prose is written by a model and
  /// finished, so it keeps the reply's own style: neither this nor [caret].
  final bool isError;

  /// Ends the text with a caret: the last section of a live detail. An error
  /// is an answer, not something still arriving, and takes none.
  final bool caret;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    assert(
      body is! DetailProse || (!isError && !caret),
      "prose is finished: no error colour, no caret",
    );
    return switch (body) {
      DetailProse(:final text) => MarkdownMessageText(
        text,
        onTapLink: (href) => openMarkdownLink(context, href),
      ),
      DetailOutput(:final text) => _block(theme, text.trimRight()),
      DetailText(:final text) => _drawn(
        theme,
        text,
        replyProseStyle(
          theme,
        ).copyWith(color: isError ? theme.colorScheme.error : null),
      ),
    };
  }

  /// [text] in [style], ending in a caret where one is due.
  Widget _drawn(ThemeData theme, String text, TextStyle style) {
    if (!caret || isError) return Text(text, style: style);
    return caretText(text, style, color: theme.colorScheme.primary);
  }

  Widget _block(ThemeData theme, String text) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(12),
    decoration: codeBlockDecoration(theme),
    child: _drawn(
      theme,
      text,
      codeBlockStyle(
        theme,
      ).copyWith(color: isError ? theme.colorScheme.error : null),
    ),
  );
}
