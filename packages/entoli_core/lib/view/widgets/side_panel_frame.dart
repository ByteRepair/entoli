import "dart:math" as math;

import "package:flutter/cupertino.dart" show CupertinoPageTransitionsBuilder;
import "package:flutter/material.dart";
import "../../model/l10n/phrases.dart";
import "../edition.dart";
import "../translation.dart";

import "desk.dart";
import "nav_drawer.dart";
import "paper.dart";

/// Where a [SidePanelFrame]'s panel is.
enum SidePanelMode {
  /// Beside the content, the window being wide enough and the panel shown.
  docked,

  /// Off screen by choice, in a window wide enough to dock it.
  hidden,

  /// The content's drawer, in a window too narrow to dock it.
  drawer,

  /// The whole window, in a window too narrow to dock it, the content kept
  /// hidden until something in the panel opens it.
  panelPage,

  /// The content as the whole window, in front of the panel, which it is
  /// left for by the back key or [NarrowPage.onHideContent].
  contentPage,

  /// The content as the whole window, in a window too narrow to dock the
  /// panel, which is not drawn there at all: back leaves the route.
  contentAlone,
}

/// What a [SidePanelFrame]'s panel becomes in a window too narrow to dock it.
sealed class SidePanelNarrow {
  const SidePanelNarrow();

  /// A drawer over the content, which is what is on screen: the chat's
  /// sidebar, over the conversation the user came for.
  const factory SidePanelNarrow.drawer() = NarrowDrawer;

  /// A page of its own, with the content pushed over it and back returning
  /// to it: settings' categories, which are the structure of the page and
  /// should not sit behind a menu button.
  const factory SidePanelNarrow.page({
    required bool contentShown,
    VoidCallback? onHideContent,
  }) = NarrowPage;

  /// Nothing: the content alone is the page. A panel that would only repeat
  /// the list the page was opened from: the providers editor, which
  /// Settings' own list of providers opens on one.
  const factory SidePanelNarrow.none() = NarrowNone;

  /// Where the panel is in a window too narrow to dock it.
  SidePanelMode get mode;
}

/// See [SidePanelNarrow.drawer].
final class NarrowDrawer extends SidePanelNarrow {
  const NarrowDrawer();

  @override
  SidePanelMode get mode => SidePanelMode.drawer;
}

/// See [SidePanelNarrow.page].
final class NarrowPage extends SidePanelNarrow {
  const NarrowPage({required this.contentShown, this.onHideContent});

  /// Whether the content is in front of the panel in a narrow window. The
  /// host's to keep; it means nothing where the panel is docked.
  final bool contentShown;

  /// What the back key runs while the content is in front of the panel —
  /// the host putting [contentShown] back to false.
  final VoidCallback? onHideContent;

  @override
  SidePanelMode get mode =>
      contentShown ? SidePanelMode.contentPage : SidePanelMode.panelPage;
}

/// See [SidePanelNarrow.none].
final class NarrowNone extends SidePanelNarrow {
  const NarrowNone();

  @override
  SidePanelMode get mode => SidePanelMode.contentAlone;
}

/// A navigation panel beside [child] where the window is at least
/// [breakpoint] wide and [shown] says so, and, where it is narrower, what
/// [narrow] says: [child]'s drawer, a page of its own that [child] is opened
/// over, or nowhere. [child] is at the same place in the tree in every mode,
/// so going from one to another — a resize, a toggle — keeps whatever state
/// it holds.
///
/// Wide, the panel and the bar lie on the desk and [child] on a sheet of
/// paper raised off it — Morning Edition's one depth; narrow, [child] is the
/// whole page and the sheet flattens into it.
///
/// [shown] is the host's to keep, and [onShow] the way the frame's own button
/// asks it to dock the panel again; the frame keeps only its drawer. What is
/// below it reads where the panel is with [SidePanelFrame.of], and offers a way
/// back to it with [SidePanelButton].
class SidePanelFrame extends StatefulWidget {
  const SidePanelFrame({
    super.key,
    required this.panel,
    required this.child,
    this.shown = true,
    this.onShow,
    this.panelWidth = navPanelWidth,
    this.breakpoint = navBreakpoint,
    this.narrow = const SidePanelNarrow.drawer(),
    this.bar,
  });

  final Widget panel;
  final Widget child;
  final bool shown;
  final VoidCallback? onShow;
  final double panelWidth;
  final double breakpoint;
  final SidePanelNarrow narrow;

  /// The frame's own bar, over the panel and [child] alike, built for the
  /// mode the frame is in: a page whose title says what is in front.
  final PreferredSizeWidget Function(SidePanelMode mode)? bar;

  /// The frame [context] is below, or null where there is none — content
  /// drawn on its own, which then has no panel to reveal.
  static SidePanel? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SidePanel>();

  @override
  State<SidePanelFrame> createState() => _SidePanelFrameState();
}

class _SidePanelFrameState extends State<SidePanelFrame> {
  final _scaffold = GlobalKey<ScaffoldState>();

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= widget.breakpoint;
        final mode = wide
            ? (widget.shown ? SidePanelMode.docked : SidePanelMode.hidden)
            : widget.narrow.mode;
        // Back from the content is to the panel rather than out of the
        // route.
        final content = PopScope(
          canPop: mode != SidePanelMode.contentPage,
          // Only the content as a page is hidden by back: docked, a pop the
          // page itself held back is its own to answer.
          onPopInvokedWithResult: (didPop, _) {
            if (didPop || mode != SidePanelMode.contentPage) return;
            if (widget.narrow case NarrowPage(:final onHideContent?)) {
              onHideContent();
            }
          },
          child: widget.child,
        );
        final bar = widget.bar?.call(mode);
        return SidePanel._(
          mode: mode,
          reveal: () => switch (mode) {
            SidePanelMode.drawer => _scaffold.currentState?.openDrawer(),
            SidePanelMode.hidden => widget.onShow?.call(),
            SidePanelMode.docked ||
            SidePanelMode.panelPage ||
            SidePanelMode.contentPage ||
            SidePanelMode.contentAlone => null,
          },
          child: Scaffold(
            key: _scaffold,
            backgroundColor: wide ? Edition.of(context).desk : null,
            appBar: bar,
            drawer: mode == SidePanelMode.drawer
                ? NavDrawer(child: widget.panel)
                : null,
            body: Row(
              children: [
                // Not there at all narrow: a window crossing the breakpoint
                // is not the user asking to see it go.
                if (wide)
                  _DockedPanel(
                    open: mode == SidePanelMode.docked,
                    width: widget.panelWidth,
                    child: widget.panel,
                  ),
                // Keyed, so the panel coming and going before it does not
                // rebuild it from nothing.
                Expanded(
                  key: const ValueKey("content"),
                  child: Sheet(
                    raised: wide,
                    besidePanel: mode == SidePanelMode.docked,
                    // Chosen by the variant alone, never the width, so a
                    // resize keeps the content where it is in the tree.
                    child: switch (widget.narrow) {
                      NarrowPage(:final contentShown, :final onHideContent) =>
                        _Pages(
                          paged: !wide,
                          contentShown: contentShown,
                          onBack: onHideContent,
                          panel: widget.panel,
                          content: content,
                        ),
                      NarrowDrawer() || NarrowNone() => content,
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// The panel and the content as two pages, the content pushed over the
/// panel by the theme's page transition, the one the page's own route was
/// pushed with, and for as long; under no page route the pages switch. Only
/// while [paged]: wide, the content is drawn at rest and a change of
/// [contentShown] lands at once. The content is wrapped the same in every
/// mode, so it is at one place in the tree whatever the width, and each page
/// is kept, hidden, while the other is in front, so neither is rebuilt from
/// nothing by the way back. Where that transition is iOS's, the content is
/// also left the way an iOS route is, by a swipe from the leading edge that
/// the slide follows: the content's `PopScope` keeps the route's own swipe
/// from taking the whole page instead.
class _Pages extends StatefulWidget {
  const _Pages({
    required this.paged,
    required this.contentShown,
    required this.onBack,
    required this.panel,
    required this.content,
  });

  final bool paged;
  final bool contentShown;
  final VoidCallback? onBack;
  final Widget panel;
  final Widget content;

  @override
  State<_Pages> createState() => _PagesState();
}

class _PagesState extends State<_Pages> with SingleTickerProviderStateMixin {
  /// The content's route animation, and the panel's secondary one.
  late final _page = AnimationController(
    vsync: this,
    value: widget.contentShown ? 1 : 0,
  )..addStatusListener((_) => setState(() {}));

  PageRoute<Object?>? _route;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = switch (ModalRoute.of(context)) {
      final PageRoute<Object?> route => route,
      _ => null,
    };
    _page
      ..duration = _route?.transitionDuration ?? Duration.zero
      ..reverseDuration = _route?.reverseTransitionDuration ?? Duration.zero;
  }

  @override
  void didUpdateWidget(_Pages old) {
    super.didUpdateWidget(old);
    if (widget.contentShown == old.contentShown) return;
    // Forward and reverse rather than animateTo, whose status ends
    // completed whichever end it reaches.
    if (!widget.paged) {
      _page.value = widget.contentShown ? 1 : 0;
    } else if (widget.contentShown) {
      _page.forward();
    } else {
      _page.reverse();
    }
  }

  @override
  void dispose() {
    _page.dispose();
    super.dispose();
  }

  bool get _swipesBack {
    final theme = Theme.of(context);
    return _route != null &&
        widget.paged &&
        widget.contentShown &&
        widget.onBack != null &&
        theme.pageTransitionsTheme.builders[theme.platform]
            is CupertinoPageTransitionsBuilder;
  }

  bool get _ltr => Directionality.of(context) == TextDirection.ltr;

  /// The share of the width a drag of [delta] is, leading edge to trailing.
  double _share(double delta) =>
      (_ltr ? delta : -delta) / (context.size?.width ?? 1);

  void _swipe(DragUpdateDetails details) =>
      _page.value -= _share(details.primaryDelta ?? 0);

  /// Back past halfway or on a fling toward the trailing edge, as a route's
  /// swipe decides.
  void _swiped(DragEndDetails details) {
    final fling = _share(details.primaryVelocity ?? 0);
    if (fling > 1 || (fling > -1 && _page.value < 0.5)) {
      widget.onBack!();
    } else {
      _page.forward();
    }
  }

  /// Under a boundary of its own, as in a route: the zoom's snapshot paints
  /// at the canvas origin, ignoring its offset. The page is on paper of its
  /// own, as a route's is on its scaffold, or the page behind shows through
  /// mid-transition; a Material rather than a colour, so ink still shows. A
  /// boundary inside too, so the slide moves the page without repainting it.
  Widget _transition(
    Animation<double> animation,
    Animation<double> secondary,
    Widget child,
  ) {
    final page = RepaintBoundary(
      child: Paper(radius: 0, lifted: false, child: child),
    );
    return RepaintBoundary(
      child: switch (_route) {
        final route? => Theme.of(context).pageTransitionsTheme.buildTransitions(
          route,
          context,
          animation,
          secondary,
          page,
        ),
        null => page,
      },
    );
  }

  // Rebuilt as the animation's status changes, not on its every tick: the
  // transitions listen to it themselves.
  @override
  Widget build(BuildContext context) {
    final paged = widget.paged;
    final animation = paged ? _page : kAlwaysCompleteAnimation;
    final padding = MediaQuery.paddingOf(context);
    return IgnorePointer(
      // As a route does: a tap mid-slide is on neither page.
      ignoring: animation.isAnimating,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (paged)
            KeyedSubtree(
              key: const ValueKey("panel"),
              child: Visibility(
                visible: !animation.isCompleted,
                maintainState: true,
                child: _transition(
                  kAlwaysCompleteAnimation,
                  animation,
                  widget.panel,
                ),
              ),
            ),
          KeyedSubtree(
            key: const ValueKey("content"),
            // Hidden outside the transition, which may paint a backdrop of
            // its own that would take the panel's taps.
            child: Visibility(
              visible: !animation.isDismissed,
              maintainState: true,
              child: _transition(
                animation,
                kAlwaysDismissedAnimation,
                widget.content,
              ),
            ),
          ),
          if (_swipesBack)
            PositionedDirectional(
              start: 0,
              top: 0,
              bottom: 0,
              // iOS's own edge, or the safe area where that is wider.
              width: math.max(20, _ltr ? padding.left : padding.right),
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onHorizontalDragUpdate: _swipe,
                onHorizontalDragEnd: _swiped,
              ),
            ),
        ],
      ),
    );
  }
}

/// The docked panel, sliding in and out at the left edge with the content
/// beside it pushed over as it does — drawn at its own width throughout and
/// clipped, so the panel is never laid out squeezed. Gone from the tree once
/// it is shut, so nothing in it holds focus or answers a search.
class _DockedPanel extends StatelessWidget {
  const _DockedPanel({
    required this.open,
    required this.width,
    required this.child,
  });

  final bool open;
  final double width;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(end: open ? 1 : 0),
      // In step with the sheet's margin beside it.
      duration: Sheet.slide,
      curve: Sheet.slideCurve,
      // Its own layer: only the clip moves while it slides, so the panel is
      // not repainted every frame.
      child: RepaintBoundary(
        child: SizedBox(width: width, child: child),
      ),
      builder: (context, shown, panel) => shown == 0
          ? const SizedBox.shrink()
          : ClipRect(
              child: SizedBox(
                width: width * shown,
                child: OverflowBox(
                  alignment: Alignment.centerRight,
                  minWidth: width,
                  maxWidth: width,
                  child: panel,
                ),
              ),
            ),
    );
  }
}

/// Where a [SidePanelFrame]'s panel is, for what is drawn beside it.
class SidePanel extends InheritedWidget {
  const SidePanel._({
    required this.mode,
    required this.reveal,
    required super.child,
  });

  final SidePanelMode mode;

  /// Bring the panel on screen: open the drawer, or dock it again. Nothing
  /// where it is docked or a page, whose way back is the back key.
  final VoidCallback reveal;

  @override
  bool updateShouldNotify(SidePanel old) => mode != old.mode;
}

/// The way back to a [SidePanelFrame]'s panel, for a page's bar: the menu
/// button, opening the drawer where the window is narrow and docking the panel
/// again where it is hidden, and nothing where it is docked or a page — a
/// page's way back is its bar's back button. [leadingOf] is that as an
/// `AppBar.leading`, which wants null rather than an empty widget, since an
/// empty one still takes the leading slot's width.
class SidePanelButton extends StatelessWidget {
  const SidePanelButton._(this.panel);

  final SidePanel panel;

  static Widget? leadingOf(BuildContext context) {
    final panel = SidePanelFrame.of(context);
    return switch (panel?.mode) {
      SidePanelMode.drawer || SidePanelMode.hidden => SidePanelButton._(panel!),
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) => IconButton(
    icon: const Icon(Icons.menu),
    tooltip: panel.mode == SidePanelMode.drawer
        ? MaterialLocalizations.of(context).openAppDrawerTooltip
        : context.tr(ViewPhrase.showSidebar),
    onPressed: panel.reveal,
  );
}
