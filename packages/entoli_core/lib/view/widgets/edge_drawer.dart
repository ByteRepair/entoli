import "dart:math" as math;

import "package:flutter/material.dart";

import "closed_by_back.dart";
import "paper.dart";

/// [child] as a strip at the right edge, over whatever this is laid over:
/// swiped in from there, and closed by a tap beside it, a swipe or the back
/// key. What is beside it is not dimmed, since what the strip does shows
/// there.
class EdgeDrawer extends StatelessWidget {
  const EdgeDrawer({super.key, required this.child});

  final Widget child;

  static const _dragWidth = 20.0;

  @override
  Widget build(BuildContext context) {
    // Android's own edge swipe is back, so this one starts inside it.
    final taken = math.max(
      MediaQuery.paddingOf(context).right,
      MediaQuery.systemGestureInsetsOf(context).right,
    );
    return DrawerController(
      alignment: DrawerAlignment.end,
      scrimColor: Colors.transparent,
      edgeDragWidth: taken + _dragWidth,
      child: ClosedByBack(
        child: Paper(
          radius: 0,
          outlined: true,
          child: SafeArea(left: false, top: false, child: child),
        ),
      ),
    );
  }
}
