import "package:flutter/material.dart";
import "package:entoli_core/view/edition.dart";
import "package:entoli_core/view/widgets/paper.dart";

/// A row of a list on the desk, which while [raised] is a slip of paper laid
/// on it — the picked chat, the open settings category. The slip paints the
/// selection, so a [ListTile] in it draws none of its own.
class PaperSlip extends StatelessWidget {
  const PaperSlip({super.key, required this.raised, required this.child});

  final bool raised;
  final Widget child;

  @override
  Widget build(BuildContext context) => Paper(
    radius: Corners.row,
    lifted: raised,
    colour: raised ? null : Colors.transparent,
    child: ListTileTheme.merge(
      selectedColor: Theme.of(context).colorScheme.onSurface,
      selectedTileColor: Colors.transparent,
      child: child,
    ),
  );
}
