import "package:flutter/material.dart";
import "package:flutter/services.dart";

import "drawer_anchor.dart";
import "nav_drawer.dart" show compactWidth;

export "drawer_anchor.dart";

/// Opens [page] in a [DrawerRoute] over [context]'s navigator.
Future<T?> openDrawer<T>(
  BuildContext context,
  WidgetBuilder page, {
  DrawerAnchor anchor = DrawerAnchor.right,
}) => Navigator.of(context).push(
  DrawerRoute<T>(
    builder: page,
    anchor: anchor,
    barrierColor: Theme.of(context).colorScheme.scrim.withValues(alpha: 0.54),
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
  ),
);

/// A page over the one beneath, which is dimmed and takes no input: a tap on
/// it, or Escape, leaves the way back does, so a `DiscardGuard` inside still
/// asks first.
///
/// Where it sits is its [anchor]'s; narrower than [compactWidth], it is a
/// plain page pushed the platform's way whatever the anchor. A resize moves
/// between the two, the page keeping its state. Pushed straight over
/// another drawer it is stacked: no scrim of its own, the one below already
/// dimming the page, and gone back from rather than closed.
class DrawerRoute<T> extends PageRoute<T> {
  DrawerRoute({
    required this.builder,
    this.anchor = DrawerAnchor.right,
    required Color barrierColor,
    required this.barrierLabel,
    super.settings,
  }) : _scrim = barrierColor;

  final WidgetBuilder builder;
  final DrawerAnchor anchor;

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
    final stacked =
        previousRoute is DrawerRoute && anchor.stacksOver(previousRoute.anchor);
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

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => _Drawer(route: this);

  // A drawer comes in by its anchor's transition, in [_Drawer].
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
  //
  // Escape is bound here rather than left to the app's DismissIntent: a
  // Scaffold in the page answers that intent for its own drawer, disabled,
  // and a disabled answer still ends the search, so a focused field would
  // keep the drawer open.
  late final Widget _page = Shortcuts(
    shortcuts: const {SingleActivator(LogicalKeyboardKey.escape): _Leave()},
    child: Actions(
      actions: {_Leave: _LeaveAction(widget.route)},
      child: KeyedSubtree(
        key: GlobalKey(),
        child: widget.route.builder(context),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final route = widget.route;
    final drawn = MediaQuery.sizeOf(context).width >= compactWidth;
    route._setDrawn(drawn);
    final page = ValueListenableBuilder(
      valueListenable: route._stacked,
      builder: (_, _, _) => InDrawer(closes: route._closes, child: _page),
    );
    if (!drawn) return page;
    return route.anchor.place(
      context,
      page,
      MediaQuery.disableAnimationsOf(context)
          ? kAlwaysCompleteAnimation
          : route._curve,
    );
  }
}

class _Leave extends Intent {
  const _Leave();
}

/// Escape, the way a tap beside the drawer goes: only while it is a drawer.
/// Disabled, the key goes on to the app as on any page.
class _LeaveAction extends Action<_Leave> {
  _LeaveAction(this.route);

  final DrawerRoute route;

  @override
  bool isEnabled(_Leave intent) => route.barrierDismissible;

  @override
  Object? invoke(_Leave intent) => route.navigator?.maybePop();
}
