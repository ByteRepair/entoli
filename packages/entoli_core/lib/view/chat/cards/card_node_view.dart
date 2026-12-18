import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../../transcript/activity.dart" show CardNode;
import "../activity/label.dart" show labelPadX;
import "card_renderer.dart";
import "first_party.dart";

/// The renderers cards are drawn by. The app's own for now; the marketplace
/// will add a source of its own here.
final cardCatalogProvider = Provider<CardCatalog>(
  (ref) => CardCatalog(const [FirstPartyCards()]),
);

/// A [CardNode]: the call's [label], and its card under it where a renderer
/// can draw it.
class CardNodeView extends ConsumerWidget {
  const CardNodeView(this.node, {super.key, required this.label});

  final CardNode node;

  /// The label drawn as any other node is, handed in by whoever draws nodes.
  final Widget label;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final card = ref
        .watch(cardCatalogProvider)
        .draw(
          context,
          node.card,
          node.run.chatId,
          state: node.state,
          write: node.write,
        );
    if (card == null) return label;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        label,
        Padding(
          padding: const EdgeInsets.fromLTRB(labelPadX, 2, labelPadX, 8),
          child: card,
        ),
      ],
    );
  }
}
