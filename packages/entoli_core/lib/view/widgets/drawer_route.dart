import "dart:math" as math;

import "package:flutter/material.dart";

import "../edition.dart";
import "nav_drawer.dart" show navBreakpoint;
import "paper.dart";

/// Opens [page] in a [DrawerRoute] over [context]'s navigator.
Future<T?> openDrawer<T>(
  BuildContext context,
  WidgetBuilder page,
) => Navigator.of(context).push(
  DrawerRoute<T>(
    builder: page,
    barrierColor: Theme.of(context).colorScheme.scrim.withValues(alpha: 0.54),
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
  ),
);

/// A page slid in from the right over the one beneath, which is dimmed and
/// takes no input: a tap on it, or Escape, leaves the way back does, so a
/// `DiscardGuard` inside still asks first.
///
/// Wide, the drawer is a sheet raised off the window's edge like the page's
/// own; narrow, it is the paper to the edge, leaving a strip to tap away on.
class DrawerRoute<T> extends PageRoute<T> {
  // A full-screen dialog so the page's bar closes with an X rather than a
  // back arrow; a drawer is left, not gone back from.
  DrawerRoute({
    required this.builder,
    required this.barrierColor,
    required this.barrierLabel,
    super.settings,
  }) : super(fullscreenDialog: true);

  final WidgetBuilder builder;

  /// How wide the drawer is where the window has the room.
  static const double width = 480;

  @override
  final Color barrierColor;

  @override
  final String barrierLabel;

  @override
  bool get opaque => false;

  @override
  bool get barrierDismissible => true;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 250);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 200);

  late final _slide = CurvedAnimation(
    parent: animation!,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  ).drive(Tween(begin: const Offset(1, 0), end: Offset.zero));

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => _Drawer(slide: _slide, child: builder(context));

  // The slide is the sheet's own, in buildPage, so it travels the drawer's
  // width rather than the window's.
  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => child;
}

class _Drawer extends StatelessWidget {
  const _Drawer({required this.slide, required this.child});

  final Animation<Offset> slide;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final wide = box.maxWidth >= navBreakpoint;
      final sheet = SizedBox(
        width: math.min(
          DrawerRoute.width,
          box.maxWidth - kMinInteractiveDimension,
        ),
        height: double.infinity,
        child: MediaQuery.removePadding(
          context: context,
          removeLeft: true,
          child: Paper(radius: wide ? Corners.sheet : 0, child: child),
        ),
      );
      // Align hits only the sheet, so a tap beside it falls to the barrier.
      return Align(
        alignment: Alignment.centerRight,
        child: Padding(
          padding: EdgeInsets.all(wide ? 10 : 0),
          child: MediaQuery.disableAnimationsOf(context)
              ? sheet
              : SlideTransition(position: slide, child: sheet),
        ),
      );
    },
  );
}
