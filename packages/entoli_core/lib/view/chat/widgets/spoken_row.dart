import "package:flutter/material.dart";

import "../../../model/caption.dart";
import "../../../model/live_voice.dart" show LiveSpeaker;
import "../../selection/rich_selection_area.dart";

/// What was said in a live conversation, as lines rather than messages: the
/// agent was not sent them. The user's are apart by their icon.
class SpokenRow extends StatelessWidget {
  const SpokenRow({super.key, required this.captions});

  final List<Caption> captions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final quiet = theme.colorScheme.onSurfaceVariant;
    return Padding(
      // The reply's gutter, as a goal's mark has.
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: RichSelectionArea(
        markdown: () => captions.map((c) => c.text).join("\n\n"),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 4,
          children: [
            for (final caption in captions)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 8,
                children: [
                  SelectionContainer.disabled(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Icon(
                        switch (caption.speaker) {
                          LiveSpeaker.user => Icons.mic_none,
                          LiveSpeaker.assistant => Icons.graphic_eq,
                        },
                        size: 16,
                        color: quiet,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      caption.text,
                      style: theme.textTheme.bodyMedium?.copyWith(color: quiet),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
