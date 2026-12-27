import "package:flutter/material.dart";

import "../activity/label.dart" show labelStyle;

/// A boundary said between the turns either side of it. Metadata rather than a
/// message: untinted, not selectable.
///
/// Two boundaries share it: the room's Omada mode changing, and a compaction
/// — the divider naming where the conversation's summary for the model began.
/// A compaction's caption opens its summary ([onTap], with the chevron that
/// says so); one whose compaction failed says why in [body], beneath the line
/// in the error colour ([isError]).
class ConversationSeparator extends StatelessWidget {
  const ConversationSeparator({
    super.key,
    required this.text,
    this.onTap,
    this.isError = false,
    this.body,
  });

  final String text;

  /// Pressing the caption opens something; null leaves it a plain line.
  final VoidCallback? onTap;

  /// The caption names a failure, in the error colour.
  final bool isError;

  final Widget? body;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = isError
        ? theme.colorScheme.error
        : theme.colorScheme.onSurfaceVariant;
    final style = theme.textTheme.bodySmall?.copyWith(color: color);
    final caption = onTap == null
        ? Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(text, style: style),
          )
        : TextButton(
            onPressed: onTap,
            // The one frameless label button, so a caption that opens looks
            // like every other label that does.
            style: labelStyle(color, style),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(text, style: style),
                const SizedBox(width: 2),
                Icon(
                  Icons.chevron_right,
                  size: 16,
                  color: color.withValues(alpha: 0.6),
                ),
              ],
            ),
          );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Divider(color: theme.colorScheme.outlineVariant)),
              caption,
              Expanded(child: Divider(color: theme.colorScheme.outlineVariant)),
            ],
          ),
          if (body != null)
            Padding(
              // The gutter a reply keeps: everything said beneath the line sits
              // inside it, the failed compaction's reason no less than a reply.
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: body!,
            ),
        ],
      ),
    );
  }
}
