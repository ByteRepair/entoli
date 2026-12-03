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
  });

  final bool open;
  final WidgetBuilder builder;

  /// The edge that stays put while the rest grows away from it.
  final UnfoldAnchor anchor;

  static const _duration = Duration(milliseconds: 200);

  /// How long it takes here: none where the platform asks for no animation.
  /// A chevron turning beside one turns over this.
  static Duration durationOf(BuildContext context) =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false
      ? Duration.zero
      : _duration;

  @override
  State<Unfold> createState() => _UnfoldState();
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
  late final _unfold = AnimationController(
    vsync: this,
    value: widget.open ? 1 : 0,
  )..addStatusListener((_) => setState(() {}));

  late final _height = CurvedAnimation(
    parent: _unfold,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );

  Widget? _last;

  @override
  void didUpdateWidget(Unfold old) {
    super.didUpdateWidget(old);
    _unfold.duration = Unfold.durationOf(context);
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
    return SizeTransition(
      sizeFactor: _height,
      axisAlignment: widget.anchor.axisAlignment,
      child: IgnorePointer(
        ignoring: !widget.open,
        child: ExcludeSemantics(excluding: !widget.open, child: _last),
      ),
    );
  }
}
