import "dart:math" as math;

import "package:entoli_core/view/edition.dart" show Corners;
import "package:entoli_core/view/widgets/paper.dart";
import "package:flutter/material.dart";

import "anchor.dart";
import "copy.dart";
import "step.dart";

/// How a tutorial ended.
enum TutorialOutcome { finished, skipped }

/// The tutorial on screen: a dimmed barrier over the whole window and, above
/// it, the current step's guide window anchored to its [TutorialAnchor].
///
/// Nothing behind the guide window can be tapped while it is up, and the app's
/// shortcut handler stands down while [TutorialSession.active].
class TutorialGuide extends StatefulWidget {
  const TutorialGuide({
    super.key,
    required this.steps,
    required this.onFinished,
    required this.onSkipped,
    this.copy = const TutorialCopy(),
  }) : assert(steps.length > 0);

  final List<TutorialStep> steps;
  final VoidCallback onFinished;
  final VoidCallback onSkipped;
  final TutorialCopy copy;

  @override
  State<TutorialGuide> createState() => _TutorialGuideState();
}

class _TutorialGuideState extends State<TutorialGuide> {
  final _layoutKey = GlobalKey();

  int _index = 0;

  /// The anchor's box in the guide's own coordinates, or null where the step
  /// has none on screen.
  Rect? _anchor;

  bool _askingSkip = false;

  @override
  void initState() {
    super.initState();
    TutorialAnchors.addListener(_scheduleMeasure);
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
  }

  @override
  void didUpdateWidget(covariant TutorialGuide oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.steps.isNotEmpty && _index >= widget.steps.length) {
      _index = widget.steps.length - 1;
    }
    _scheduleMeasure();
  }

  @override
  void dispose() {
    TutorialAnchors.removeListener(_scheduleMeasure);
    super.dispose();
  }

  void _scheduleMeasure() {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
  }

  void _measure() {
    if (!mounted) return;
    final step = widget.steps[_index];
    final global = step.anchor == null
        ? null
        : TutorialAnchors.globalRectOf(step.anchor!);
    Rect? local;
    final box = _layoutKey.currentContext?.findRenderObject();
    if (global != null && box is RenderBox && box.hasSize) {
      local = Rect.fromPoints(
        box.globalToLocal(global.topLeft),
        box.globalToLocal(global.bottomRight),
      );
    }
    if (local != _anchor) setState(() => _anchor = local);
  }

  void _next() {
    if (_index >= widget.steps.length - 1) {
      widget.onFinished();
      return;
    }
    setState(() => _index++);
    _scheduleMeasure();
  }

  void _previous() {
    if (_index == 0) return;
    setState(() => _index--);
    _scheduleMeasure();
  }

  Future<void> _askSkip() async {
    if (_askingSkip) return;
    _askingSkip = true;
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(widget.copy.skipTitle),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.copy.skipBody),
              const SizedBox(height: 16),
              Text(
                widget.copy.skipReplay,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(widget.copy.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(widget.copy.skipConfirm),
            ),
          ],
        ),
      );
      if (confirmed == true && mounted) widget.onSkipped();
    } finally {
      _askingSkip = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final step = widget.steps[_index];
    // A build can follow a layout change — a resize, or the anchor appearing —
    // so ask again where the anchor is once this frame has laid out.
    _scheduleMeasure();
    return PopScope(
      canPop: false,
      child: FocusScope(
        autofocus: true,
        child: Stack(
          children: [
            Positioned.fill(
              child: ModalBarrier(
                dismissible: false,
                color: theme.colorScheme.scrim.withValues(alpha: 0.45),
              ),
            ),
            Positioned.fill(
              child: CustomSingleChildLayout(
                key: _layoutKey,
                delegate: _GuideLayout(anchor: _anchor),
                child: _GuideWindow(
                  step: step,
                  copy: widget.copy,
                  canGoBack: _index > 0,
                  onPrevious: _previous,
                  onNext: _next,
                  onSkip: _askSkip,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GuideWindow extends StatelessWidget {
  const _GuideWindow({
    required this.step,
    required this.copy,
    required this.canGoBack,
    required this.onPrevious,
    required this.onNext,
    required this.onSkip,
  });

  final TutorialStep step;
  final TutorialCopy copy;
  final bool canGoBack;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 360),
      child: Paper(
        radius: Corners.card,
        lifted: true,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(step.title, style: theme.textTheme.titleMedium),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    tooltip: copy.skip,
                    visualDensity: VisualDensity.compact,
                    onPressed: onSkip,
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(right: 8, bottom: 4),
                  child: step.content(context),
                ),
              ),
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Row(
                  children: [
                    TextButton(
                      onPressed: canGoBack ? onPrevious : null,
                      child: Text(copy.previous),
                    ),
                    const Spacer(),
                    FilledButton(onPressed: onNext, child: Text(copy.next)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Places the guide window beside the anchor, or in the middle where there is
/// none, kept inside the window's margins.
class _GuideLayout extends SingleChildLayoutDelegate {
  const _GuideLayout({this.anchor});

  final Rect? anchor;

  static const _margin = 16.0;
  static const _gap = 16.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final maxWidth = math.max(
      0.0,
      math.min(360.0, constraints.maxWidth - _margin * 2),
    );
    final maxHeight = math.max(0.0, constraints.maxHeight - _margin * 2);
    return BoxConstraints(maxWidth: maxWidth, maxHeight: maxHeight);
  }

  double _clamp(double value, double min, double max) =>
      value.clamp(min, math.max(min, max)).toDouble();

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final anchor = this.anchor;
    final maxX = size.width - childSize.width - _margin;
    final maxY = size.height - childSize.height - _margin;
    if (anchor == null) {
      return Offset(
        _clamp((size.width - childSize.width) / 2, _margin, maxX),
        _clamp((size.height - childSize.height) / 2, _margin, maxY),
      );
    }

    final centredX = anchor.center.dx - childSize.width / 2;
    final below = anchor.bottom + _gap;
    if (below + childSize.height <= size.height - _margin) {
      return Offset(_clamp(centredX, _margin, maxX), below);
    }

    final above = anchor.top - _gap - childSize.height;
    if (above >= _margin) {
      return Offset(_clamp(centredX, _margin, maxX), above);
    }

    final centredY = anchor.center.dy - childSize.height / 2;
    final right = anchor.right + _gap;
    if (right + childSize.width <= size.width - _margin) {
      return Offset(right, _clamp(centredY, _margin, maxY));
    }

    final left = anchor.left - _gap - childSize.width;
    if (left >= _margin) {
      return Offset(left, _clamp(centredY, _margin, maxY));
    }

    return Offset(
      _clamp(centredX, _margin, maxX),
      _clamp(below, _margin, maxY),
    );
  }

  @override
  bool shouldRelayout(covariant _GuideLayout oldDelegate) =>
      oldDelegate.anchor != anchor;
}
