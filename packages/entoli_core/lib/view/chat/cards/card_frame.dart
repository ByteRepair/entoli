import "package:flutter/material.dart";

import "../../edition.dart" show Corners;
import "../../widgets/unfold.dart";

/// The box every card is drawn in: a wash set apart within the reply rather
/// than paper lifted off it.
class CardFrame extends StatelessWidget {
  const CardFrame({super.key, required this.child});

  final Widget child;

  /// Wide enough for a week of weather, narrow enough to read as a card.
  static const maxWidth = 440.0;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: maxWidth),
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(Corners.card),
      ),
      // Here rather than in a card, so no card has to animate its own change.
      child: UnfoldResize(
        child: Padding(padding: const EdgeInsets.all(14), child: child),
      ),
    ),
  );
}

/// A hairline between the rows of a card.
class CardRule extends StatelessWidget {
  const CardRule({super.key});

  @override
  Widget build(BuildContext context) => const Divider(height: 17, thickness: 1);
}
