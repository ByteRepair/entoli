import "package:flutter/material.dart";

/// A boundary said between the turns either side of it. Metadata rather than a
/// message: untinted, not selectable.
///
/// Two boundaries share it: the room's Omada mode changing, and a compaction
/// — the divider naming where the conversation's summary for the model began.
/// The compaction's [body] is the summary itself, rendered beneath the line
/// like a reply is; the mode flip has no furniture beneath it.
class ConversationSeparator extends StatelessWidget {
  const ConversationSeparator({super.key, required this.text, this.body});

  final String text;

  final Widget? body;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Divider(color: theme.colorScheme.outlineVariant)),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  text,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              Expanded(child: Divider(color: theme.colorScheme.outlineVariant)),
            ],
          ),
          if (body != null)
            Padding(
              // The gutter a reply keeps: everything the model wrote sits
              // inside it, the summary no less than a bubble.
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: body!,
            ),
        ],
      ),
    );
  }
}
