import "package:entoli_core/view/widgets/unfold.dart";
import "package:flutter/material.dart";

/// What [builder] builds, folded under a [label] and a chevron to press.
class Disclosure extends StatelessWidget {
  const Disclosure({
    super.key,
    required this.label,
    required this.open,
    required this.onToggle,
    required this.builder,
  });

  final String label;
  final bool open;
  final VoidCallback onToggle;
  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      TextButton.icon(
        style: TextButton.styleFrom(padding: EdgeInsets.zero),
        icon: UnfoldTurn(
          open: open,
          turns: 0.5,
          child: const Icon(Icons.expand_more),
        ),
        label: Text(label),
        onPressed: onToggle,
      ),
      Unfold(open: open, builder: builder),
    ],
  );
}
