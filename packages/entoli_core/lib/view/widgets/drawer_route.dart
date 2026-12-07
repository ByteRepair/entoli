import "package:flutter/material.dart";

import "desk.dart";
import "nav_drawer.dart" show compactWidth, navBreakpoint;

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
/// Wide, the drawer is a [Sheet] raised off the window's edge like the
/// page's own; narrower, it is the paper to the edge; narrower than
/// [compactWidth], it is a plain page pushed the platform's way. A resize
/// moves between the three, the page keeping its state. Pushed straight over
/// another drawer it is stacked: no scrim of its own, the one below already
/// dimming the page, and gone back from rather than closed.
class DrawerRoute<T> extends PageRoute<T> {
  DrawerRoute({
    required this.builder,
    required Color barrierColor,
    required this.barrierLabel,
    super.settings,
  }) : _scrim = barrierColor;

  final WidgetBuilder builder;

  /// How wide the drawer is.
  static const double width = 480;

  /// Whether it is a drawer rather than a page: kept by [_Drawer] from the
  /// window, and a field because the framework reads the barrier's getters
  /// outside a build.
  bool _drawn = true;

  // The scope builds the transition before [_Drawer] has looked at the
  // window, so the first frame goes by the window as it is pushed.
  @override
  void install() {
    super.install();
    final window = navigator!.context
        .getInheritedWidgetOfExactType<MediaQuery>()
        ?.data
        .size;
    if (window != null) _drawn = window.width >= compactWidth;
  }

  void _setDrawn(bool drawn) {
    if (drawn == _drawn) return;
    _drawn = drawn;
    _rebuildScope();
  }

  bool _rebuildPending = false;

  /// The barrier and the transition are the route's scope's, built above
  /// [_Drawer] and so not in this frame.
  void _rebuildScope() {
    if (_rebuildPending) return;
    _rebuildPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _rebuildPending = false;
      if (isActive) changedInternalState();
    });
  }

  /// Whether the route below is a drawer too. A notifier, since [_Drawer]
  /// is built once and the route below can change under it.
  final _stacked = ValueNotifier(false);

  @override
  void didChangePrevious(Route<dynamic>? previousRoute) {
    super.didChangePrevious(previousRoute);
    final stacked = previousRoute is DrawerRoute;
    if (stacked == _stacked.value) return;
    _stacked.value = stacked;
    _rebuildScope();
  }

  /// Left by closing, with a scrim: a drawer over a page, not one stacked on
  /// another.
  bool get _closes => _drawn && !_stacked.value;

  final Color _scrim;

  // As a page there is nothing beside it to dim, and nothing to tap or press
  // Escape at; the barrier stays, to keep the page beneath from input and
  // from a screen reader.
  @override
  Color? get barrierColor => _closes ? _scrim : null;

  @override
  bool get barrierDismissible => _drawn;

  @override
  final String barrierLabel;

  @override
  bool get opaque => false;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 250);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 200);

  late final _curve = CurvedAnimation(
    parent: animation!,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );
  late final _slide = _curve.drive(
    Tween(begin: const Offset(1, 0), end: Offset.zero),
  );

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => _Drawer(route: this);

  // A drawer's slide is the sheet's own, in [_Drawer], so it travels the
  // drawer's width rather than the window's.
  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => _drawn
      ? child
      : Theme.of(context).pageTransitionsTheme.buildTransitions(
          this,
          context,
          animation,
          secondaryAnimation,
          child,
        );

  @override
  void dispose() {
    _curve.dispose();
    _stacked.dispose();
    super.dispose();
  }
}

/// Whether the page below is in a drawer that is left by closing rather than
/// gone back from — one over a page, not stacked on another drawer: what
/// [PageBar] draws its way out by.
class InDrawer extends InheritedWidget {
  const InDrawer({super.key, required this.closes, required super.child});

  final bool closes;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<InDrawer>()?.closes ?? false;

  @override
  bool updateShouldNotify(InDrawer old) => closes != old.closes;
}

class _Drawer extends StatefulWidget {
  const _Drawer({required this.route});

  final DrawerRoute route;

  @override
  State<_Drawer> createState() => _DrawerState();
}

class _DrawerState extends State<_Drawer> {
  // Built once and kept under a key, so a resize rebuilds none of the page
  // and moving it between drawer and page keeps its state.
  late final Widget _page = KeyedSubtree(
    key: GlobalKey(),
    child: widget.route.builder(context),
  );

  @override
  Widget build(BuildContext context) {
    final window = MediaQuery.sizeOf(context).width;
    final drawn = window >= compactWidth;
    widget.route._setDrawn(drawn);
    final page = ValueListenableBuilder(
      valueListenable: widget.route._stacked,
      builder: (_, _, _) =>
          InDrawer(closes: widget.route._closes, child: _page),
    );
    if (!drawn) return page;
    final sheet = SizedBox(
      width: DrawerRoute.width,
      height: double.infinity,
      child: Sheet(
        raised: window >= navBreakpoint,
        child: MediaQuery.removePadding(
          context: context,
          removeLeft: true,
          child: page,
        ),
      ),
    );
    // Align hits only the sheet, so a tap beside it falls to the barrier.
    return Align(
      alignment: Alignment.centerRight,
      child: MediaQuery.disableAnimationsOf(context)
          ? sheet
          : SlideTransition(position: widget.route._slide, child: sheet),
    );
  }
}
