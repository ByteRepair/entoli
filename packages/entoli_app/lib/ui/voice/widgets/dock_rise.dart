import "package:entoli_core/view/widgets/unfold.dart";
import "package:flutter/material.dart";

/// What stands where the composer goes, changed by voice mode coming and
/// going: the [dock] rises into place over [child] as it fades in, and sinks
/// out the same way, the conversation above making room as it does.
class DockRise extends StatelessWidget {
  const DockRise({super.key, required this.dock, required this.child});

  /// Voice mode's dock, null while it is off.
  final Widget? dock;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    alignment: Alignment.bottomCenter,
    children: [
      Unfold(open: dock == null, rises: true, builder: (_) => child),
      Unfold(open: dock != null, rises: true, builder: (_) => dock!),
    ],
  );
}
