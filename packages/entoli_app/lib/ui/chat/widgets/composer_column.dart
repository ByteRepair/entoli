import "package:flutter/material.dart";

import "capped_scroll.dart";

/// What the turn shows above the composer and the composer itself: the two
/// share the height the page gives them, the conversation keeping
/// [conversationShare] of it while [surface] scrolls as one and [composer]
/// stays pinned below it. A composer too tall for that share keeps its own
/// height, the strips taking what is left.
class ComposerColumn extends StatelessWidget {
  const ComposerColumn({
    super.key,
    required this.surface,
    required this.composer,
  });

  final Widget surface;
  final Widget composer;

  /// The share of the height the conversation keeps for itself.
  static const conversationShare = 0.25;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      if (!box.hasBoundedHeight) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [surface, composer],
        );
      }
      final reserve = box.maxHeight * conversationShare;
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: LayoutBuilder(
              builder: (context, free) => CappedScroll(
                maxHeight: free.maxHeight >= reserve
                    ? free.maxHeight - reserve
                    : free.maxHeight,
                child: surface,
              ),
            ),
          ),
          composer,
        ],
      );
    },
  );
}
