import "package:entoli_core/view/widgets/unfold.dart";
import "package:flutter/material.dart";

/// A part of the composer's row that comes and goes: while not [shown] it
/// gives its width back to the field, animated.
class Tucked extends StatelessWidget {
  const Tucked({
    super.key,
    required this.shown,
    this.alignment = Alignment.centerRight,
    required this.child,
  });

  final bool shown;

  /// The edge it grows out of, toward the field: the left one for a part that
  /// stands left of the field.
  final Alignment alignment;
  final Widget child;

  @override
  Widget build(BuildContext context) => UnfoldResize(
    alignment: alignment,
    child: shown ? child : const SizedBox.shrink(),
  );
}
