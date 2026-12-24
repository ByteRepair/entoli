import "package:entoli_core/view/edition.dart";
import "package:flutter/material.dart";

/// The wash every strip above the composer sits on: the margin, the
/// `surfaceContainerHighest` and the `Corners.row` radius. A [Material] rather
/// than a painted box, so the ink of what is tapped in a strip lands on the
/// wash and not under it.
class StripSurface extends StatelessWidget {
  const StripSurface({
    super.key,
    required this.child,
    this.padding = EdgeInsets.zero,
  });

  final Widget child;

  /// The strip's own padding, inside the wash.
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Material(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(Corners.row),
        clipBehavior: Clip.antiAlias,
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}
