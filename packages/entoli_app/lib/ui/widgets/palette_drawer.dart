import "package:flutter/material.dart";

import "package:entoli_core/view/widgets/drawer_route.dart";

/// Opens [palette] as a box in the middle of the window, or the whole screen
/// on a phone, moving between the two as the window is resized.
Future<T?> openPalette<T>(BuildContext context, Widget palette) =>
    openDrawer<T>(
      context,
      (_) => Scaffold(body: SafeArea(child: palette)),
      anchor: DrawerAnchor.center,
    );

/// The way out a palette carries where it is a page rather than a box, which
/// has the barrier around it for that: `PageBar`'s leading button by the same
/// [InDrawer], for a palette with no bar.
class PaletteBack extends StatelessWidget {
  const PaletteBack({super.key});

  @override
  Widget build(BuildContext context) =>
      InDrawer.of(context) ? const SizedBox.shrink() : const BackButton();
}
