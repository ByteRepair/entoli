import "package:flutter/widgets.dart";

/// [child], unfolding to its height as [open] turns true and folding away as
/// it turns false. Folded shut, nothing is built.
///
/// While folding away it keeps showing the child it last had open, so a
/// caller may hand it an empty box the moment it closes and still see what it
/// held fold away.
class Unfold extends StatefulWidget {
  const Unfold({
    super.key,
    required this.open,
    required this.child,
    this.anchor = UnfoldAnchor.top,
  });

  final bool open;
  final Widget child;

  /// The edge that stays put while the rest grows away from it.
  final UnfoldAnchor anchor;

  static const duration = Duration(milliseconds: 200);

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
    duration: Unfold.duration,
    value: widget.open ? 1 : 0,
  )..addStatusListener((_) => setState(() {}));

  late final _height = CurvedAnimation(
    parent: _unfold,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );

  late Widget _shown = widget.child;

  @override
  void didUpdateWidget(Unfold old) {
    super.didUpdateWidget(old);
    if (widget.open) {
      _shown = widget.child;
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
    if (_unfold.isDismissed) return const SizedBox.shrink();
    return SizeTransition(
      sizeFactor: _height,
      axisAlignment: widget.anchor.axisAlignment,
      child: _shown,
    );
  }
}
