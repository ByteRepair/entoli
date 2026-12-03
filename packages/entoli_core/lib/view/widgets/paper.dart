import "package:flutter/material.dart";

import "../edition.dart";

/// A sheet of Morning Edition's paper with corners of [radius]: lifted off
/// whatever is beneath by the edition's shadow while [lifted], and edged by
/// a hairline where [outlined]. [colour] stands in for the paper — clear,
/// for a slip that is only paper while it is picked.
///
/// A [Material] rather than a painted box, so ink lands on the paper and not
/// under it, and what is inside is clipped to the corners.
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
    final edition = Edition.of(context);
    final corners = BorderRadius.circular(radius);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: corners,
        boxShadow: lifted ? edition.shadow : null,
      ),
      child: Material(
        color: colour ?? edition.paper,
        // Square, a clip would cost a layer and cut nothing.
        clipBehavior: radius == 0 ? Clip.none : Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: corners,
          side: outlined
              ? BorderSide(color: Theme.of(context).colorScheme.outlineVariant)
              : BorderSide.none,
        ),
        child: child,
      ),
    );
  }
}
