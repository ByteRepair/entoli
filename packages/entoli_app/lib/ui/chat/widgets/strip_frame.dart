import "package:entoli_core/view/widgets/unfold.dart";
import "package:flutter/material.dart";

import "strip_surface.dart";

/// The frame the strips above the composer share: a header row whose chevron
/// turns as its body unfolds beneath it ([Unfold]), on a [StripSurface]. See
/// "The task list, on screen" in `packages/entoli_app/lib/ui/chat/AGENTS.md`.
class StripFrame extends StatelessWidget {
  const StripFrame({
    super.key,
    required this.open,
    required this.onToggle,
    required this.header,
    required this.body,
    required this.chevronLabel,
  });

  final bool open;
  final VoidCallback onToggle;

  /// The header row's children, before the chevron.
  final List<Widget> header;

  /// What unfolds under the header while [open].
  final WidgetBuilder body;

  /// Names the chevron for a screen reader, saying what a tap does.
  final String chevronLabel;

  @override
  Widget build(BuildContext context) {
    return StripSurface(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: onToggle,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                children: [
                  ...header,
                  UnfoldTurn(
                    open: open,
                    turns: 0.5,
                    child: Icon(
                      Icons.expand_more,
                      size: 18,
                      semanticLabel: chevronLabel,
                    ),
                  ),
                ],
              ),
            ),
          ),
          Unfold(open: open, builder: body),
        ],
      ),
    );
  }
}
