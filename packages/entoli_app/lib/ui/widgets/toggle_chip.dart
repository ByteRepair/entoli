import "package:flutter/material.dart";

/// A chip with a leading mark in the label rather than the avatar slot, which
/// a [ChoiceChip] paints its check over; its width animates so a `ChipRow`
/// around it re-flows rather than snapping.
class ToggleChip extends StatelessWidget {
  const ToggleChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onSelected,
    this.leading,
  });

  final Widget label;
  final Widget? leading;
  final bool selected;
  final ValueChanged<bool> onSelected;

  @override
  Widget build(BuildContext context) => AnimatedSize(
    duration: const Duration(milliseconds: 180),
    curve: Curves.easeOut,
    child: ChoiceChip(
      label: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (leading case final leading?)
            Padding(padding: const EdgeInsets.only(right: 6), child: leading),
          label,
        ],
      ),
      selected: selected,
      onSelected: onSelected,
    ),
  );
}
