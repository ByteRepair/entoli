import "package:entoli_core/view/widgets/decorative_motion.dart";
import "package:flutter/material.dart";

/// What stands where the composer goes, changed by voice mode coming and
/// going: the dock rises into place as it fades in, and sinks out the same
/// way, the conversation above making room as it does.
class DockRise extends StatelessWidget {
  const DockRise({super.key, required this.voice, required this.child});

  /// Whether [child] is voice mode's.
  final bool voice;
  final Widget child;

  static const _takes = Duration(milliseconds: 280);
  static final _rise = Tween(begin: const Offset(0, 0.12), end: Offset.zero);

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: DecorativeMotion.of(context) ? _takes : Duration.zero,
    switchInCurve: Curves.easeOutCubic,
    switchOutCurve: Curves.easeInCubic,
    layoutBuilder: (current, previous) => Stack(
      alignment: Alignment.bottomCenter,
      children: [...previous, ?current],
    ),
    transitionBuilder: (child, animation) => SizeTransition(
      sizeFactor: animation,
      // Its bottom edge stays put: the top is what moves.
      axisAlignment: -1,
      child: FadeTransition(
        opacity: animation,
        child: SlideTransition(
          position: _rise.animate(animation),
          child: child,
        ),
      ),
    ),
    child: KeyedSubtree(key: ValueKey(voice), child: child),
  );
}
