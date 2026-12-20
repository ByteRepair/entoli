import "package:entoli_core/view/widgets/unfold.dart";
import "package:flutter/material.dart";

/// What stands where the composer goes, changed by voice mode coming and
/// going: the [dock] rises into place over [child] as it fades in, and sinks
/// out the same way, the conversation above making room as it does. Where it
/// [keepsChild], as at Cephalon's desk, the dock rises above the composer
/// rather than in its place.
class DockRise extends StatelessWidget {
  const DockRise({
    super.key,
    required this.dock,
    required this.child,
    this.keepsChild = false,
  });

  /// Voice mode's dock, null while it is off.
  final Widget? dock;
  final Widget child;
  final bool keepsChild;

  @override
  Widget build(BuildContext context) {
    final dock = Unfold(
      open: this.dock != null,
      rises: true,
      builder: (_) => this.dock!,
    );
    if (keepsChild) {
      return Column(mainAxisSize: MainAxisSize.min, children: [dock, child]);
    }
    return Stack(
      alignment: Alignment.bottomCenter,
      children: [
        Unfold(open: this.dock == null, rises: true, builder: (_) => child),
        dock,
      ],
    );
  }
}
