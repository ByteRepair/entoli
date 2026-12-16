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

  // Static, so a rebuild hands the switcher the same two and it redoes
  // nothing.
  static Widget _stacked(Widget? current, List<Widget> previous) => Stack(
    alignment: Alignment.bottomCenter,
    children: [...previous, ?current],
  );

  static Widget _risen(Widget child, Animation<double> animation) =>
      SizeTransition(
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
      );

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    // None where the platform asks for no animation.
    duration: MediaQuery.maybeDisableAnimationsOf(context) ?? false
        ? Duration.zero
        : _takes,
    switchInCurve: Curves.easeOutCubic,
    switchOutCurve: Curves.easeInCubic,
    layoutBuilder: _stacked,
    transitionBuilder: _risen,
    child: KeyedSubtree(key: ValueKey(voice), child: child),
  );
}
