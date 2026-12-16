import "package:flutter/widgets.dart";

/// What [builder] builds, unfolding to its height as [open] turns true and
/// folding away as it turns false. Shut, [builder] is not called at all.
///
/// While folding away it keeps showing what it last built open, untouchable,
/// so a caller with nothing left to show the moment it closes still sees it
/// fold, and nothing in it answers a tap meant for what replaced it.
class Unfold extends StatefulWidget {
  const Unfold({
    super.key,
    required this.open,
    required this.builder,
    this.anchor = UnfoldAnchor.top,
    this.rises = false,
  });

  final bool open;
  final WidgetBuilder builder;

  /// The edge that stays put while the rest grows away from it.
  final UnfoldAnchor anchor;

  /// Whether it fades in and slides up as it unfolds, taking longer over it:
  /// for what takes another's place rather than opening under it.
  final bool rises;

  @override
  State<Unfold> createState() => _UnfoldState();
}

/// How long an [Unfold] and what moves in step with it take: none where the
/// platform asks for no animation.
Duration unfoldDurationOf(BuildContext context, {bool rises = false}) =>
    MediaQuery.maybeDisableAnimationsOf(context) ?? false
    ? Duration.zero
    : Duration(milliseconds: rises ? 280 : 200);

/// A chevron beside an [Unfold], turning [turns] as it opens, in step.
class UnfoldTurn extends StatelessWidget {
  const UnfoldTurn({
    super.key,
    required this.open,
    required this.turns,
    required this.child,
  });

  final bool open;
  final double turns;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedRotation(
    turns: open ? turns : 0,
    duration: unfoldDurationOf(context),
    child: child,
  );
}

/// [child], easing to each new size rather than jumping to it, in an
/// [Unfold]'s time.
class UnfoldResize extends StatelessWidget {
  const UnfoldResize({
    super.key,
    this.alignment = Alignment.topCenter,
    required this.child,
  });

  /// What stays put while the rest grows away from it.
  final Alignment alignment;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedSize(
    duration: unfoldDurationOf(context),
    curve: Curves.easeOutCubic,
    alignment: alignment,
    child: child,
  );
}

enum UnfoldAnchor {
  /// Grows downward: a folder's contents under its row.
  top(-1),

  /// Grows upward: a menu over a field at the foot of the page.
  bottom(1);

  const UnfoldAnchor(this.axisAlignment);
  final double axisAlignment;
}

class _UnfoldState extends State<Unfold> with SingleTickerProviderStateMixin {
  late final _unfold =
      AnimationController(
        vsync: this,
        value: widget.open ? 1 : 0,
        // Only the end of a fold changes what is built; starting one comes
        // with a rebuild already.
      )..addStatusListener((status) {
        if (status.isDismissed) setState(() {});
      });

  late final _height = CurvedAnimation(
    parent: _unfold,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );

  static final _rise = Tween(begin: const Offset(0, 0.12), end: Offset.zero);

  Widget? _last;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _unfold.duration = unfoldDurationOf(context, rises: widget.rises);
  }

  @override
  void didUpdateWidget(Unfold old) {
    super.didUpdateWidget(old);
    if (widget.open) {
      _unfold.forward();
    } else {
      _unfold.reverse();
    }
  }

  @override
  void dispose() {
    _height.dispose();
    _unfold.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_unfold.isDismissed) {
      _last = null;
      return const SizedBox.shrink();
    }
    if (widget.open) _last = widget.builder(context);
    final shown = IgnorePointer(
      ignoring: !widget.open,
      child: ExcludeSemantics(excluding: !widget.open, child: _last),
    );
    return SizeTransition(
      sizeFactor: _height,
      axisAlignment: widget.anchor.axisAlignment,
      child: widget.rises
          ? FadeTransition(
              opacity: _height,
              child: SlideTransition(
                position: _rise.animate(_height),
                child: shown,
              ),
            )
          : shown,
    );
  }
}
