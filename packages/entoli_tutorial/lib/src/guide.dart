import "dart:math" as math;

import "package:entoli_core/view/edition.dart" show Corners;
import "package:entoli_core/view/ui_hold.dart" show UiHold;
import "package:entoli_core/view/widgets/anchor.dart";
import "package:entoli_core/view/widgets/paper.dart";
import "package:flutter/foundation.dart" show listEquals;
import "package:flutter/material.dart";
import "package:flutter/scheduler.dart" show SchedulerBinding, SchedulerPhase;

import "copy.dart";
import "signal.dart";
import "step.dart";

/// How a tutorial ended.
enum TutorialOutcome { finished, skipped }

/// How wide the guide window may be.
const _windowWidth = 360.0;

/// The tutorial on screen: a dimmed barrier over the whole window and, above
/// it, the current step's guide window anchored to its [Anchor]s.
///
/// Nothing behind the guide window can be tapped while it is up, bar an
/// interactive step's anchors, which stay lit and live; a highlighted step's
/// anchors are lit too but blocked, unless the step names some of them in
/// [TutorialStep.live]. The focus is held to the guide and the live anchors so
/// no other widget on the page can be reached, and the app's shortcut handler
/// stands down while [UiHold.held].
///
/// A step with a [TutorialStep.passesOn] signal keeps Next disabled until it
/// fires, and one with a [TutorialStep.awaits] anchor until that anchor is on
/// screen. The last step's forward button ends the tutorial and says Finish.
class TutorialGuide extends StatefulWidget {
  const TutorialGuide({
    super.key,
    required this.steps,
    required this.onFinished,
    required this.onSkipped,
    this.onClosed,
    this.copy = const TutorialCopy(),
  }) : assert(steps.length > 0);

  final List<TutorialStep> steps;
  final VoidCallback onFinished;
  final VoidCallback onSkipped;

  /// Called when the guide leaves the tree without the user finishing or
  /// skipping it, as when the app is torn down underneath it.
  final VoidCallback? onClosed;
  final TutorialCopy copy;

  @override
  State<TutorialGuide> createState() => _TutorialGuideState();
}

class _TutorialGuideState extends State<TutorialGuide>
    with WidgetsBindingObserver {
  final _layoutKey = GlobalKey();
  final _guideKey = GlobalKey();
  final _focus = FocusScopeNode(debugLabel: "TutorialGuide");
  final _skipFocus = FocusScopeNode(debugLabel: "TutorialSkip");

  int _index = 0;

  /// Each anchor's box in the guide's own coordinates, under the id it came
  /// in as; none where the step has none on screen.
  List<_Hole> _holes = const [];

  /// The whole box the anchors make, which the window is placed off; null with
  /// no anchor on screen.
  Rect? get _anchor => _holes.isEmpty
      ? null
      : _holes
            .map((hole) => hole.box.rect)
            .reduce((whole, rect) => whole.expandToInclude(rect));

  /// The steps whose signal has fired; kept so walking back to one leaves its
  /// Next open.
  final _passed = <String>{};

  /// Whether the step's [TutorialStep.awaits] anchor is on screen.
  bool _awaited = true;

  bool _confirmingSkip = false;

  /// Whether the guide handed the tutorial back to the app, so [onClosed] is
  /// for a teardown only.
  bool _ended = false;

  bool _measureScheduled = false;

  /// The step's content, built once per step: a rebuild that only moved a hole
  /// has nothing to say to it.
  Widget? _content;
  int _contentIndex = -1;

  TutorialStep get _step => widget.steps[_index];

  /// Each step's 1-based chapter; the last is the chapter count.
  late List<int> _chapters = _chaptersOf(widget.steps);

  static List<int> _chaptersOf(List<TutorialStep> steps) {
    final chapters = <int>[];
    for (final (i, step) in steps.indexed) {
      final same =
          i > 0 && step.chapter != null && step.chapter == steps[i - 1].chapter;
      chapters.add(chapters.isEmpty ? 1 : chapters.last + (same ? 0 : 1));
    }
    return chapters;
  }

  /// Whether Next waits on a signal that has not fired or an anchor that is
  /// not on screen.
  bool get _awaiting =>
      (_step.passesOn != null && !_passed.contains(_step.id)) || !_awaited;

  @override
  void initState() {
    super.initState();
    UiHold.enter();
    WidgetsBinding.instance.addObserver(this);
    Anchors.addListener(_scheduleMeasure);
    TutorialSignals.addListener(_onSignal);
    FocusManager.instance.addListener(_holdFocus);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _showStep(0);
    });
  }

  @override
  void didUpdateWidget(covariant TutorialGuide oldWidget) {
    super.didUpdateWidget(oldWidget);
    _chapters = _chaptersOf(widget.steps);
    if (widget.steps.isNotEmpty && _index >= widget.steps.length) {
      _index = widget.steps.length - 1;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    UiHold.leave();
    FocusManager.instance.removeListener(_holdFocus);
    TutorialSignals.removeListener(_onSignal);
    Anchors.removeListener(_scheduleMeasure);
    _focus.dispose();
    _skipFocus.dispose();
    if (!_ended) widget.onClosed?.call();
    super.dispose();
  }

  /// A resize moves every anchor and the window with them.
  @override
  void didChangeMetrics() => _scheduleMeasure();

  void _scheduleMeasure() {
    if (!mounted || _measureScheduled) return;
    _measureScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measureScheduled = false;
      _measure();
    });
    // An anchor that moved says so once its frame has drawn, and nothing else
    // may be asking for a frame after that. A measure asked for while a frame
    // is building runs at the end of it, so it needs no frame of its own.
    final building =
        SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks;
    if (!building && !WidgetsBinding.instance.hasScheduledFrame) {
      WidgetsBinding.instance.scheduleFrame();
    }
  }

  /// A signal passes only the step that is up: one fired on another step, or
  /// before it, is not the user doing this one.
  void _onSignal(TutorialSignal signal) {
    if (!mounted) return;
    final step = _step;
    if (step.passesOn?.id != signal.id || _passed.contains(step.id)) return;
    setState(() => _passed.add(step.id));
    if (step.advance) _advance();
  }

  List<_Hole> _anchorsOf(TutorialStep step) {
    final layout = _layoutKey.currentContext?.findRenderObject();
    if (layout is! RenderBox || !layout.hasSize) return const [];
    return [
      for (final id in step.anchors)
        if (Anchors.boxOf(id) case final box?)
          (
            id: id,
            box: (
              rect: Rect.fromPoints(
                layout.globalToLocal(box.rect.topLeft),
                layout.globalToLocal(box.rect.bottomRight),
              ),
              radius: box.radius,
            ),
          ),
    ];
  }

  bool _awaitsMet(TutorialStep step) {
    final awaits = step.awaits;
    return awaits == null || Anchors.boxOf(awaits) != null;
  }

  /// Brings the step's anchors into view where one sits past the edge of the
  /// scrollable holding it, so the hole and the window point at something the
  /// user can see: a list longer than the window runs past it.
  void _reveal(TutorialStep step) {
    for (final id in step.anchors) {
      final context = Anchors.contextOf(id);
      if (context == null) continue;
      final scrollable = Scrollable.maybeOf(context);
      if (scrollable == null) continue;
      final box = context.findRenderObject();
      final viewport = scrollable.context.findRenderObject();
      if (box is! RenderBox || viewport is! RenderBox) continue;
      if (!box.hasSize || !viewport.hasSize) continue;
      final shown = viewport.localToGlobal(Offset.zero) & viewport.size;
      final rect = box.localToGlobal(Offset.zero) & box.size;
      final within =
          rect.top >= shown.top &&
          rect.bottom <= shown.bottom &&
          rect.left >= shown.left &&
          rect.right <= shown.right;
      if (within) continue;
      Scrollable.ensureVisible(context, alignment: 0.5);
    }
  }

  void _measure() {
    if (!mounted) return;
    final step = _step;
    final holes = _anchorsOf(step);
    final awaited = _awaitsMet(step);
    if (listEquals(holes, _holes) && awaited == _awaited) return;
    // The page a step opens as it comes up shows its anchors a frame or more
    // later, so scroll each into view as it arrives.
    final known = {for (final hole in _holes) hole.id};
    final arrived = holes.any((hole) => !known.contains(hole.id));
    // The anchor showing up is the user's action landing, which is the gate
    // opening; arriving at a step that already has it is not.
    final opened = !_awaited && awaited;
    setState(() {
      _holes = holes;
      _awaited = awaited;
    });
    if (arrived) _reveal(step);
    if (opened && step.advance) _advance();
  }

  /// Keeps the focus to the tutorial: the page is out of reach, so the only
  /// widgets there that may hold the focus are the step's live anchors.
  /// Anything else that asks for it — a field the app focuses on its own, or
  /// the next stop after a Tab out of an anchor — hands it back. The skip
  /// question holds it while it is up, whatever the step let the user into.
  void _holdFocus() {
    if (!mounted) return;
    final focused = FocusManager.instance.primaryFocus;
    if (focused == null) return;
    final context = focused.context;
    if (context == null) return;
    if (_confirmingSkip) {
      if (!_skipFocus.hasFocus) _skipFocus.requestFocus();
      return;
    }
    if (identical(focused, _focus)) return;
    if (_within(_guideKey.currentContext, context)) return;
    if (_inAnchors(context)) return;
    _focus.requestFocus();
  }

  /// Whether the anchor [id] takes taps and typing on the step that is up.
  bool _isLive(String id) => switch (_step.mode) {
    TutorialStepMode.blocked => false,
    TutorialStepMode.interactive => true,
    TutorialStepMode.highlighted => _step.live.contains(id),
  };

  bool _inAnchors(BuildContext node) => _step.anchors.any(
    (id) => _isLive(id) && _within(Anchors.contextOf(id), node),
  );

  static bool _within(BuildContext? ancestor, BuildContext node) {
    if (ancestor == null) return false;
    if (identical(ancestor, node)) return true;
    var found = false;
    node.visitAncestorElements((element) {
      if (identical(element, ancestor)) {
        found = true;
        return false;
      }
      return true;
    });
    return found;
  }

  /// Moves on to the next step, or ends the tutorial on the last one.
  void _advance() {
    if (_index >= widget.steps.length - 1) {
      _ended = true;
      widget.onFinished();
      return;
    }
    _showStep(_index + 1);
  }

  void _next() {
    if (_awaiting) return;
    _advance();
  }

  void _previous() {
    if (_index == 0) return;
    _showStep(_index - 1);
  }

  /// Turns to another step, taking the focus back from whatever the last one
  /// let the user into.
  void _showStep(int index) {
    final step = widget.steps[index];
    setState(() {
      _index = index;
      _holes = _anchorsOf(step);
      _awaited = _awaitsMet(step);
    });
    _reveal(step);
    _focus.requestFocus();
    step.onShown?.call(context);
  }

  void _askSkip() {
    if (_confirmingSkip) return;
    setState(() => _confirmingSkip = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _confirmingSkip) _skipFocus.requestFocus();
    });
  }

  void _cancelSkip() {
    if (!_confirmingSkip) return;
    setState(() => _confirmingSkip = false);
    _focus.requestFocus();
  }

  void _confirmSkip() {
    if (!_confirmingSkip) return;
    _ended = true;
    widget.onSkipped();
  }

  /// The step's content, built once for as long as the step is up.
  Widget _contentOf(TutorialStep step) {
    if (_content == null || _contentIndex != _index) {
      _content = step.content(context);
      _contentIndex = _index;
    }
    return _content!;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final step = _step;
    final dim = theme.colorScheme.scrim.withValues(alpha: 0.45);
    // A build can follow a layout change — a resize, or the anchor appearing —
    // so ask again where the anchor is once this frame has laid out.
    _scheduleMeasure();
    // A highlighted or interactive step leaves a hole over each anchor; only
    // the step's live anchors let taps through.
    final holes = step.mode == TutorialStepMode.blocked
        ? const <_Hole>[]
        : _holes;
    final boxes = [for (final hole in holes) hole.box];
    final live = [
      for (final hole in holes)
        if (_isLive(hole.id)) hole.box,
    ];
    return FocusScope(
      key: _guideKey,
      node: _focus,
      autofocus: true,
      child: Stack(
        children: [
          Positioned.fill(
            child: boxes.isEmpty
                ? ModalBarrier(dismissible: false, color: dim)
                : MouseRegion(
                    // The dimmed area keeps its plain cursor and the page's
                    // hover; the anchors keep their own.
                    cursor: SystemMouseCursors.basic,
                    hitTestBehavior: HitTestBehavior.deferToChild,
                    child: _GuideScrim(color: dim, holes: boxes, live: live),
                  ),
          ),
          Positioned.fill(
            child: CustomSingleChildLayout(
              key: _layoutKey,
              delegate: _GuideLayout(anchor: _anchor),
              child: _GuideWindow(
                title: step.title,
                progress: widget.copy.progress(
                  _chapters[_index],
                  _chapters.last,
                ),
                content: _contentOf(step),
                copy: widget.copy,
                canGoBack: _index > 0,
                canGoNext: !_awaiting,
                last: _index == widget.steps.length - 1,
                onPrevious: _previous,
                onNext: _next,
                onSkip: _askSkip,
              ),
            ),
          ),
          if (_confirmingSkip) ...[
            Positioned.fill(
              child: ModalBarrier(
                dismissible: true,
                onDismiss: _cancelSkip,
                color: dim,
              ),
            ),
            Positioned.fill(
              child: Center(
                child: FocusScope(
                  node: _skipFocus,
                  child: AlertDialog(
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
                        onPressed: _cancelSkip,
                        child: Text(widget.copy.cancel),
                      ),
                      FilledButton(
                        onPressed: _confirmSkip,
                        child: Text(widget.copy.skipConfirm),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// An anchor's box in the guide's own coordinates, under the id it came in as.
typedef _Hole = ({String id, AnchorBox box});

/// [box] rounded no further than it fits, cut to [window].
RRect? _holeShape(AnchorBox box, Rect window) {
  final clipped = box.rect.intersect(window);
  if (clipped.isEmpty) return null;
  final radius = math.min(box.radius, clipped.shortestSide / 2);
  return RRect.fromRectAndRadius(clipped, Radius.circular(radius));
}

/// Dims the window but for [holes], and takes the hit outside them, so only
/// the [live] holes the step lets through and the guide window above stay
/// live.
class _GuideScrim extends LeafRenderObjectWidget {
  const _GuideScrim({
    required this.color,
    required this.holes,
    required this.live,
  });

  final Color color;
  final List<AnchorBox> holes;

  /// The holes a tap or a typed key reaches the page under; the rest show the
  /// page but keep it shut.
  final List<AnchorBox> live;

  @override
  _RenderGuideScrim createRenderObject(BuildContext context) =>
      _RenderGuideScrim(color, holes, live);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderGuideScrim renderObject,
  ) {
    renderObject
      ..color = color
      ..holes = holes
      ..live = live;
  }
}

class _RenderGuideScrim extends RenderBox {
  _RenderGuideScrim(this._color, this._holes, this._live);

  Color _color;
  set color(Color value) {
    if (value == _color) return;
    _color = value;
    markNeedsPaint();
  }

  List<AnchorBox> _holes;
  set holes(List<AnchorBox> value) {
    if (listEquals(value, _holes)) return;
    _holes = value;
    markNeedsPaint();
  }

  List<AnchorBox> _live;
  set live(List<AnchorBox> value) {
    if (listEquals(value, _live)) return;
    _live = value;
  }

  @override
  void performLayout() {
    size = constraints.biggest;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final paint = Paint()..color = _color;
    final window = offset & size;
    final path = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(window);
    var cut = 0;
    for (final hole in _holes) {
      final shape = _holeShape((
        rect: hole.rect.shift(offset),
        radius: hole.radius,
      ), window);
      if (shape == null) continue;
      path.addRRect(shape);
      cut++;
    }
    if (cut == 0) {
      context.canvas.drawRect(window, paint);
      return;
    }
    context.canvas.drawPath(path, paint);
  }

  @override
  bool hitTestSelf(Offset position) {
    final window = Offset.zero & size;
    return !_live.any(
      (hole) => _holeShape(hole, window)?.contains(position) ?? false,
    );
  }
}

class _GuideWindow extends StatelessWidget {
  const _GuideWindow({
    required this.title,
    required this.progress,
    required this.content,
    required this.copy,
    required this.canGoBack,
    required this.canGoNext,
    required this.last,
    required this.onPrevious,
    required this.onNext,
    required this.onSkip,
  });

  final String title;
  final String progress;
  final Widget content;
  final TutorialCopy copy;
  final bool canGoBack;
  final bool canGoNext;

  /// Whether this is the last step, whose forward button ends the tutorial.
  final bool last;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: _windowWidth),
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
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          progress,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        Text(title, style: theme.textTheme.titleMedium),
                      ],
                    ),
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
                  child: content,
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
                    FilledButton(
                      onPressed: canGoNext ? onNext : null,
                      child: Text(last ? copy.finish : copy.next),
                    ),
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
      math.min(_windowWidth, constraints.maxWidth - _margin * 2),
    );
    final maxHeight = math.max(0.0, constraints.maxHeight - _margin * 2);
    return BoxConstraints(maxWidth: maxWidth, maxHeight: maxHeight);
  }

  double _clamp(double value, double min, double max) =>
      value.clamp(min, math.max(min, max)).toDouble();

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final maxX = size.width - childSize.width - _margin;
    final maxY = size.height - childSize.height - _margin;
    Offset place(double x, double y) =>
        Offset(_clamp(x, _margin, maxX), _clamp(y, _margin, maxY));

    final anchor = this.anchor;
    if (anchor == null) {
      return place(
        (size.width - childSize.width) / 2,
        (size.height - childSize.height) / 2,
      );
    }

    final centredX = anchor.center.dx - childSize.width / 2;
    final below = place(centredX, anchor.bottom + _gap);
    if (anchor.bottom + _gap + childSize.height <= size.height - _margin) {
      return below;
    }

    final above = anchor.top - _gap - childSize.height;
    if (above >= _margin) return place(centredX, above);

    final centredY = anchor.center.dy - childSize.height / 2;
    final right = anchor.right + _gap;
    if (right + childSize.width <= size.width - _margin) {
      return place(right, centredY);
    }

    final left = anchor.left - _gap - childSize.width;
    if (left >= _margin) return place(left, centredY);

    // Nowhere fits whole: a step's anchors can span the window. Take whichever
    // side, clamped inside it, hides the least of what the step points at.
    var best = below;
    var hidden = double.infinity;
    for (final offset in [
      below,
      place(centredX, above),
      place(right, centredY),
      place(left, centredY),
    ]) {
      final overlap = (offset & childSize).intersect(anchor);
      final area = overlap.width <= 0 || overlap.height <= 0
          ? 0.0
          : overlap.width * overlap.height;
      if (area < hidden) {
        hidden = area;
        best = offset;
      }
    }
    return best;
  }

  @override
  bool shouldRelayout(covariant _GuideLayout oldDelegate) =>
      oldDelegate.anchor != anchor;
}
