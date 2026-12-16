import "package:flutter/material.dart";

/// A part of the composer's row that comes and goes: while not [shown] it
/// gives its width back to the field, animated. It grows out of its right
/// edge, toward the field.
class Tucked extends StatelessWidget {
  const Tucked({super.key, required this.shown, required this.child});

  final bool shown;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedSize(
    duration: const Duration(milliseconds: 180),
    curve: Curves.easeOut,
    alignment: Alignment.centerRight,
    child: shown ? child : const SizedBox.shrink(),
  );
}
