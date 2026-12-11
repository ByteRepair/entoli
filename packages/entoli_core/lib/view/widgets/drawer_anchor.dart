import "dart:ui" show lerpDouble;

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
  static const right = RightAnchor(width: 480);

  /// As [right], narrower: a short list rather than a form.
  static const narrow = RightAnchor(width: 360);

  /// A box in the middle: a picker over whatever is open.
  static const center = CenterAnchor();

  /// Whether this drawer, pushed straight over one at [below], hides it
  /// enough to be stacked on it: no scrim of its own, and gone back from.
  /// Only one in the same place does; a box in the middle leaves most of a
  /// right sheet in sight, to be dimmed.
  bool stacksOver(DrawerAnchor below) => below == this;

  /// [page] placed in the window, coming in as [entering] runs from 0 to 1.
  /// Only the page is hit, so a tap beside it falls to the barrier.
  Widget place(BuildContext context, Widget page, Animation<double> entering);
}

final class RightAnchor extends DrawerAnchor {
  const RightAnchor({required this.width});

  final double width;

  static final _offscreen = Tween(begin: const Offset(1, 0), end: Offset.zero);

  // One per route's animation, since [place] runs on every frame of a resize.
  static final _slides = Expando<Animation<Offset>>();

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
        position: _slides[entering] ??= entering.drive(_offscreen),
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

  // One per route's animation, since [place] runs on every frame of a resize.
  static final _growths = Expando<Animation<double>>();

  /// Whether the box runs the window's height, flat against top and bottom:
  /// where the right drawer goes flat, or where the window is too short to
  /// float it.
  static bool _fills(Size window) =>
      window.width < navBreakpoint || window.height < size.height + 2 * margin;

  @override
  Widget place(BuildContext context, Widget page, Animation<double> entering) {
    final window = MediaQuery.sizeOf(context);
    final fill = _fills(window);
    final width = (window.width - 2 * margin).clamp(0.0, size.width);
    // Only the switch between floating and filling animates; within either,
    // the box follows the window as it is dragged.
    final box = TweenAnimationBuilder<double>(
      tween: Tween(end: fill ? 1 : 0),
      duration: Sheet.slide,
      curve: Sheet.slideCurve,
      builder: (context, filled, child) => SizedBox(
        width: width,
        height: lerpDouble(size.height, window.height, filled),
        child: child,
      ),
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
        child: ScaleTransition(
          scale: _growths[entering] ??= entering.drive(_grow),
          child: box,
        ),
      ),
    );
  }
}
