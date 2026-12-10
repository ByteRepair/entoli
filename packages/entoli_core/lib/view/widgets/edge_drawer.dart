import "dart:math" as math;

import "package:flutter/material.dart";

import "closed_by_back.dart";
import "paper.dart";

/// [child] as a strip at the right edge, over whatever this is laid over:
/// swiped in from there, and closed by a tap beside it, a swipe or the back
/// key. What is beside it is not dimmed, since what the strip does shows
/// there. [controller] is the way in from outside it.
class EdgeDrawer extends StatefulWidget {
  const EdgeDrawer({super.key, this.controller, required this.child});

  final EdgeDrawerController? controller;
  final Widget child;

  @override
  State<EdgeDrawer> createState() => _EdgeDrawerState();
}

class _EdgeDrawerState extends State<EdgeDrawer> {
  final _drawer = GlobalKey<DrawerControllerState>();
  bool _open = false;

  @override
  void initState() {
    super.initState();
    widget.controller?._attach(this);
  }

  @override
  void didUpdateWidget(EdgeDrawer old) {
    super.didUpdateWidget(old);
    if (old.controller == widget.controller) return;
    old.controller?._detach(this);
    widget.controller?._attach(this);
  }

  @override
  void dispose() {
    widget.controller?._detach(this);
    super.dispose();
  }

  void _toggle() {
    final drawer = _drawer.currentState;
    _open ? drawer?.close() : drawer?.open();
  }

  static const _dragWidth = 20.0;

  @override
  Widget build(BuildContext context) {
    // Android's own edge swipe is back, so this one starts inside it.
    final taken = math.max(
      MediaQuery.paddingOf(context).right,
      MediaQuery.systemGestureInsetsOf(context).right,
    );
    return DrawerController(
      key: _drawer,
      drawerCallback: (open) => _open = open,
      alignment: DrawerAlignment.end,
      scrimColor: Colors.transparent,
      edgeDragWidth: taken + _dragWidth,
      child: ClosedByBack(
        child: Paper(
          radius: 0,
          outlined: true,
          child: SafeArea(left: false, top: false, child: widget.child),
        ),
      ),
    );
  }
}

/// An [EdgeDrawer] from outside it, which comes and goes with the room there
/// is for what it holds.
class EdgeDrawerController extends ChangeNotifier {
  _EdgeDrawerState? _drawer;
  bool _disposed = false;

  bool get attached => _drawer != null;

  void toggle() => _drawer?._toggle();

  void _attach(_EdgeDrawerState drawer) {
    _drawer = drawer;
    _tell();
  }

  void _detach(_EdgeDrawerState drawer) {
    if (_drawer != drawer) return;
    _drawer = null;
    _tell();
  }

  /// After the frame: a drawer comes and goes while one is being built.
  void _tell() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!_disposed) notifyListeners();
  });

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Opens and closes [controller]'s drawer; nothing where there is none.
class EdgeDrawerButton extends StatelessWidget {
  const EdgeDrawerButton({
    super.key,
    required this.controller,
    required this.icon,
    required this.tooltip,
  });

  final EdgeDrawerController controller;
  final IconData icon;
  final String tooltip;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) => controller.attached
        ? IconButton(
            icon: Icon(icon),
            tooltip: tooltip,
            onPressed: controller.toggle,
          )
        : const SizedBox.shrink(),
  );
}
