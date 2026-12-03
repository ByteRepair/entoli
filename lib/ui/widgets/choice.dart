import "package:flutter/material.dart";

/// One of a row of round things to pick: a Bot Avatar's colour. The ring the
/// selected one wears is here rather than at each row, which is what keeps
/// them the same ring.
class Choice extends StatelessWidget {
  const Choice({
    super.key,
    required this.tooltip,
    required this.selected,
    required this.onTap,
    this.label,
    this.fill,
    this.gradient,
    this.size = 30,
  });

  final String tooltip;
  final bool selected;
  final VoidCallback onTap;

  /// What a reader is told, where the choice draws no text of its own.
  final String? label;
  final Color? fill;

  /// Painted over [fill] where given.
  final Gradient? gradient;
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      selected: selected,
      button: true,
      label: label,
      child: Tooltip(
        message: tooltip,
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: fill,
              gradient: gradient,
              shape: BoxShape.circle,
              border: Border.all(
                color: selected ? scheme.primary : scheme.outlineVariant,
                width: selected ? 2 : 1,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
