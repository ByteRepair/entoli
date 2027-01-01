import "package:entoli_core/view/widgets/unfold.dart";
import "package:flutter/material.dart";

import "strip_surface.dart";

/// How many rows an unfolded strip's body shows before scrolling the rest.
const stripBodyRows = 6;

/// The frame the strips above the composer share: a header row whose chevron
/// turns as its body unfolds beneath it ([Unfold]), on a [StripSurface]. The
/// body shows at most [stripBodyRows] rows of [rowHeight] and scrolls the rest,
/// so a long list cannot climb the window. See "The task list, on screen" in
/// `packages/entoli_app/lib/ui/chat/widgets/AGENTS.md`.
class StripFrame extends StatelessWidget {
  const StripFrame({
    super.key,
    required this.open,
    required this.onToggle,
    required this.header,
    required this.body,
    required this.chevronLabel,
    required this.rowHeight,
  });

  final bool open;
  final VoidCallback onToggle;

  /// The header row's children, before the chevron.
  final List<Widget> header;

  /// What unfolds under the header while [open].
  final WidgetBuilder body;

  /// Names the chevron for a screen reader, saying what a tap does.
  final String chevronLabel;

  /// How tall one row of the body stands, text scaling included.
  final double rowHeight;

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
          Unfold(
            open: open,
            builder: (context) => _StripBody(
              maxHeight: rowHeight * stripBodyRows,
              child: body(context),
            ),
          ),
        ],
      ),
    );
  }
}

/// How tall one line of [style] stands in [context], at the reader's text
/// size.
double stripLineHeight(BuildContext context, TextStyle? style) {
  final painter = TextPainter(
    text: TextSpan(text: "Ag", style: style),
    textScaler: MediaQuery.textScalerOf(context),
    textDirection: Directionality.of(context),
    maxLines: 1,
  )..layout();
  final height = painter.height;
  painter.dispose();
  return height;
}

/// A strip's unfolded body, held to [maxHeight] so what does not fit scrolls
/// in place.
class _StripBody extends StatefulWidget {
  const _StripBody({required this.maxHeight, required this.child});

  final double maxHeight;
  final Widget child;

  @override
  State<_StripBody> createState() => _StripBodyState();
}

class _StripBodyState extends State<_StripBody> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(maxHeight: widget.maxHeight),
    child: Scrollbar(
      controller: _scroll,
      child: SingleChildScrollView(
        controller: _scroll,
        primary: false,
        child: widget.child,
      ),
    ),
  );
}
