import "package:flutter/material.dart";

import "../edition.dart";
import "desk.dart";
import "nav_drawer.dart" show navBreakpoint;
import "paper.dart";

/// Where a [DrawerRoute] puts its page while it is a drawer, and how the
/// page comes in. Below `compactWidth` every anchor is a plain page alike.
sealed class DrawerAnchor {
  const DrawerAnchor();

  /// Against the window's right edge, the full height: a form about the
  /// page beneath.
  static const right = RightAnchor();

  /// A box in the middle: a picker over whatever is open.
  static const center = CenterAnchor();

  /// [page] placed in the window, coming in as [entering] runs from 0 to 1.
  /// Only the page is hit, so a tap beside it falls to the barrier.
  Widget place(BuildContext context, Widget page, Animation<double> entering);
}

final class RightAnchor extends DrawerAnchor {
  const RightAnchor();

  static const double width = 480;

  static final _offscreen = Tween(begin: const Offset(1, 0), end: Offset.zero);

  @override
  Widget place(BuildContext context, Widget page, Animation<double> entering) {
    final sheet = SizedBox(
      width: width,
      height: double.infinity,
      child: Sheet(
        raised: MediaQuery.sizeOf(context).width >= navBreakpoint,
        child: MediaQuery.removePadding(
          context: context,
          removeLeft: true,
          child: page,
        ),
      ),
    );
    return Align(
      alignment: Alignment.centerRight,
      // The sheet's own slide, so it travels the drawer's width rather than
      // the window's.
      child: SlideTransition(
        position: entering.drive(_offscreen),
        child: sheet,
      ),
    );
  }
}

final class CenterAnchor extends DrawerAnchor {
  const CenterAnchor();

  static const Size size = Size.square(560);

  /// Kept clear around the box while it floats.
  static const double margin = 24;

  static final _grow = Tween(begin: 0.96, end: 1.0);

  /// Whether the box runs the window's height, flat against top and bottom:
  /// where the right drawer goes flat, or where the window is too short to
  /// float it.
  static bool fills(Size window) =>
      window.width < navBreakpoint || window.height < size.height + 2 * margin;

  @override
  Widget place(BuildContext context, Widget page, Animation<double> entering) {
    final window = MediaQuery.sizeOf(context);
    final fill = fills(window);
    // Sized explicitly rather than constrained, so crossing into or out of
    // [fills] animates like the sheet's margin does.
    final box = AnimatedContainer(
      duration: Sheet.slide,
      curve: Sheet.slideCurve,
      width: (window.width - 2 * margin).clamp(0, size.width),
      height: fill ? window.height : size.height,
      child: Paper(
        radius: fill ? 0 : Corners.sheet,
        child: MediaQuery.removePadding(
          context: context,
          removeLeft: true,
          removeTop: !fill,
          removeRight: true,
          removeBottom: !fill,
          child: page,
        ),
      ),
    );
    return Center(
      child: FadeTransition(
        opacity: entering,
        child: ScaleTransition(scale: entering.drive(_grow), child: box),
      ),
    );
  }
}
