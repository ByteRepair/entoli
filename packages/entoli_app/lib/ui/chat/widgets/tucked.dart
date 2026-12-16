import "package:entoli_core/view/widgets/unfold.dart";
import "package:flutter/material.dart";

/// A part of the composer's row that comes and goes: while not [shown] it
/// gives its width back to the field, animated. It grows toward the field, out
/// of the edge [alignment] names: the right one, unless it stands left of it.
class Tucked extends StatelessWidget {
  const Tucked({
    super.key,
    required this.shown,
    this.alignment = Alignment.centerRight,
    required this.child,
  });

  final bool shown;
  final Alignment alignment;
  final Widget child;

  @override
  Widget build(BuildContext context) => UnfoldResize(
    alignment: alignment,
    child: shown ? child : const SizedBox.shrink(),
  );
}
