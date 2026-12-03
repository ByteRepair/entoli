import "package:flutter/material.dart";
import "package:entoli_core/view/edition.dart";
import "package:entoli_core/view/widgets/paper.dart";

import "side_panel_frame.dart";

/// A row of a list on the desk, which while [raised] is a slip of paper laid
/// on it — the picked chat, the open settings category. The slip paints the
/// selection, so a [ListTile] in it draws none of its own. Where the list is
/// a page of its own it lies on the sheet, not the desk, and paper on paper
/// is no depth at all: there the picked row is a tint.
class PaperSlip extends StatelessWidget {
  const PaperSlip({super.key, required this.raised, required this.child});

  final bool raised;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final onSheet = switch (SidePanelFrame.of(context)?.mode) {
      SidePanelMode.panelPage || SidePanelMode.contentPage => true,
      _ => false,
    };
    final tile = ListTileTheme.merge(
      selectedColor: scheme.onSurface,
      selectedTileColor: onSheet
          ? scheme.surfaceContainerHigh
          : Colors.transparent,
      child: child,
    );
    // Only the picked row on the desk is paper; the rest need none, the
    // list's own Material taking their ink.
    return raised && !onSheet ? Paper(radius: Corners.row, child: tile) : tile;
  }
}
