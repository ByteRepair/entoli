import "package:flutter/material.dart";
import "package:entoli_core/model/reply_plain_text.dart";
import "package:entoli_core/model/quote.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/action_icon.dart";

import "../../../app/embed_text.dart";
import "../../../core/l10n/translation.dart";

/// Something in the composer that is not typed text: drawn in the field as a
/// widget, sent as the markdown it stands for. The field holds one character
/// in its place (see `ComposerController`).
///
/// A new kind of thing to put in a message is a subclass, and a reader in
/// `ComposerController.readers`.
abstract class ComposerEmbed implements Embed {
  const ComposerEmbed();

  /// A block is drawn as wide as its line.
  @override
  bool get block => true;

  /// Drawn where its character is.
  Widget build(BuildContext context, VoidCallback remove);
}

/// Reads one paragraph of a message back into the embed that wrote it, or
/// null where it is not one of its.
typedef EmbedReader = ComposerEmbed? Function(String block);

class QuoteEmbed extends ComposerEmbed {
  const QuoteEmbed(this.quote);

  final Quote quote;

  static QuoteEmbed? read(String block) {
    final quote = Quote.tryParse(block);
    // Only the exact markdown a quote sends as: typed text that merely looks
    // like a blockquote comes back as typed.
    if (quote == null || quote.markdown != block) return null;
    return QuoteEmbed(quote);
  }

  @override
  String get markdown => quote.markdown;

  @override
  Widget build(BuildContext context, VoidCallback remove) =>
      QuoteCard(quote: quote, onRemove: remove);
}

/// The passage under the handle it answers, cut to a few lines: the whole of
/// it is in the message.
class QuoteCard extends StatelessWidget {
  const QuoteCard({super.key, required this.quote, required this.onRemove});

  final Quote quote;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 2),
      padding: const EdgeInsets.fromLTRB(10, 6, 2, 6),
      decoration: BoxDecoration(
        // A card, unlike a reply's quote (`replyStyleSheet`), which is a bar
        // alone: this one is a thing in the composer that can be removed.
        color: theme.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(8),
        border: Border(
          left: BorderSide(color: theme.colorScheme.primary, width: 3),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (quote.handle != null)
                  Text(
                    quote.handle!,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.primary,
                    ),
                  ),
                Text(
                  const ReplyPlainText().of(quote.text).trim(),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          ActionIcon(
            icon: Icons.close,
            tooltip: context.tr.chat.removeQuote,
            onPressed: onRemove,
          ),
        ],
      ),
    );
  }
}
