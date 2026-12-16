import "package:flutter/material.dart";

/// What stands where the composer goes, changed by voice mode coming and
/// going: the [dock] rises into place over [child] as it fades in, and sinks
/// out the same way, the conversation above making room as it does.
class DockRise extends StatefulWidget {
  const DockRise({super.key, required this.dock, required this.child});

  /// Voice mode's dock, null while it is off.
  final Widget? dock;
  final Widget child;

  @override
  State<DockRise> createState() => _DockRiseState();
}

class _DockRiseState extends State<DockRise>
    with SingleTickerProviderStateMixin {
  static const _takes = Duration(milliseconds: 280);

  late final _controller = AnimationController(
    vsync: this,
    duration: _takes,
    value: widget.dock == null ? 0 : 1,
  )..addStatusListener((_) => setState(() {}));
  late final _docked = _eased(_controller);
  late final _undocked = _eased(ReverseAnimation(_controller));

  /// The dock on its way out, which the widget no longer has.
  late Widget? _dock = widget.dock;

  static CurvedAnimation _eased(Animation<double> parent) => CurvedAnimation(
    parent: parent,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );

  @override
  void didUpdateWidget(DockRise old) {
    super.didUpdateWidget(old);
    final dock = widget.dock;
    _dock = dock ?? _dock;
    if ((dock == null) == (old.dock == null)) return;
    // At once where the platform asks for no animation.
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _controller.value = dock == null ? 0 : 1;
    } else {
      dock == null ? _controller.reverse() : _controller.forward();
    }
  }

  @override
  void dispose() {
    _docked.dispose();
    _undocked.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    alignment: Alignment.bottomCenter,
    children: [
      if (!_controller.isCompleted)
        _Risen(
          key: const ValueKey(false),
          animation: _undocked,
          child: widget.child,
        ),
      if (_dock case final dock? when !_controller.isDismissed)
        _Risen(key: const ValueKey(true), animation: _docked, child: dock),
    ],
  );
}

class _Risen extends StatelessWidget {
  const _Risen({super.key, required this.animation, required this.child});

  final Animation<double> animation;
  final Widget child;

  static final _rise = Tween(begin: const Offset(0, 0.12), end: Offset.zero);

  @override
  Widget build(BuildContext context) => SizeTransition(
    sizeFactor: animation,
    // Its bottom edge stays put: the top is what moves.
    axisAlignment: -1,
    child: FadeTransition(
      opacity: animation,
      child: SlideTransition(position: _rise.animate(animation), child: child),
    ),
  );
}
