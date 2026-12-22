import "package:flutter/material.dart";
import "../edition.dart";
import "paper.dart";

import "side_panel_frame.dart";

/// A list row that while [raised] is a slip of paper on the desk — the picked
/// chat, the open settings category — painting the selection, so a [ListTile]
/// in it draws none of its own. On a page of its own the list lies on the
/// sheet, where paper on paper is no depth at all: the picked row is a tint.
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
