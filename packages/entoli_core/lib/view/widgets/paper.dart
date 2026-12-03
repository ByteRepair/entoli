import "package:flutter/material.dart";

import "../edition.dart";

/// A sheet of Morning Edition's paper with corners of [radius]: lifted off
/// whatever is beneath by the edition's shadow while [lifted], and edged by
/// a hairline where [outlined]. [colour] stands in for the paper — clear,
/// for a slip that is only paper while it is picked.
///
/// The paper is the scheme's `surface`. A [Material] rather than a painted
/// box, so ink lands on the paper and not under it; what is inside is
/// clipped to the corners by a rounded rect, cheaper than the path a shaped
/// [Material] would clip with.
class Paper extends StatelessWidget {
  const Paper({
    super.key,
    required this.radius,
    this.lifted = true,
    this.outlined = false,
    this.colour,
    required this.child,
  });

  final double radius;
  final bool lifted;
  final bool outlined;
  final Color? colour;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final corners = BorderRadius.circular(radius);
    final paper = Material(
      color: colour ?? scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: corners,
        side: outlined
            ? BorderSide(color: scheme.outlineVariant)
            : BorderSide.none,
      ),
      child: child,
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: corners,
        boxShadow: lifted ? Edition.of(context).shadow : null,
      ),
      // Square, a clip would cost a layer and cut nothing.
      child: radius == 0
          ? paper
          : ClipRRect(borderRadius: corners, child: paper),
    );
  }
}
