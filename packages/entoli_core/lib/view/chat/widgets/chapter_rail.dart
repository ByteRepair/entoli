import "dart:math" as math;

import "package:flutter/foundation.dart" show ValueListenable;
import "package:flutter/gestures.dart" show kPrimaryButton;
import "package:flutter/material.dart";

import "../../../transcript/chapters.dart";
export "../../../transcript/chapters.dart";
import "../../translation.dart";

/// The conversation's table of contents: a tick per prompt beside the column,
/// the one being read picked out, a fork where the turn has other threads.
/// It is beside the column only where the margin has room for it, so it never
/// moves the conversation over, and in an [EdgeDrawer] elsewhere.
///
/// A press selects, not a tap, and so does every move while pressed: dragging
/// a mouse or a finger along the rail scrubs the conversation from prompt to
/// prompt. One [Listener] over the whole rail rather than one per tick,
/// because a pointer stays with the widget it went down on, and a tick's own
/// handler would never hear the drag reach the next one. The rail does not
/// scroll — a drag on it is a scrub — so ticks close up to fit when there are
/// more than its height holds at their usual pitch.
class ChapterRail extends StatefulWidget {
  const ChapterRail({
    super.key,
    required this.chapters,
    required this.current,
    required this.onSelect,
    this.inDrawer = false,
  });

  /// The width it needs beside the column.
  static const double width = 56;

  final List<Chapter> chapters;

  /// Which chapter is in view. A notifier so the scroll redraws the rail and
  /// nothing else.
  final ValueListenable<int?> current;

  /// Go to chapter [index]. [scrubbing] is a move during a press rather than
  /// the press itself, which wants to land at once rather than animate.
  final void Function(int index, {required bool scrubbing}) onSelect;

  /// Whether it is in a drawer, under a finger: a sideways swipe is the
  /// drawer's, and a press says which prompt it is on, as a hover would.
  final bool inDrawer;

  @override
  State<ChapterRail> createState() => _ChapterRailState();
}

class _ChapterRailState extends State<ChapterRail> {
  static const _pitch = 18.0;
  static const _minPitch = 4.0;
  static const _pad = 16.0;

  /// The tick the press is on, so a move within it selects nothing again.
  int? _pressed;

  /// The ticks' tooltips, in a drawer.
  final _labels = <int, GlobalKey<TooltipState>>{};

  int _at(double y, double pitch) =>
      (y / pitch).floor().clamp(0, widget.chapters.length - 1);

  void _press(Offset at, double pitch, {required bool scrubbing}) {
    final i = _at(at.dy, pitch);
    if (scrubbing && i == _pressed) return;
    _pressed = i;
    if (widget.inDrawer) {
      Tooltip.dismissAllToolTips();
      _labels[i]?.currentState?.ensureTooltipVisible();
    }
    widget.onSelect(i, scrubbing: scrubbing);
  }

  void _release() {
    _pressed = null;
    if (widget.inDrawer) Tooltip.dismissAllToolTips();
  }

  /// [ticks], selected as they are pressed: at once, or in a drawer once the
  /// press is not a swipe.
  Widget _pressable(Widget ticks, double pitch) {
    void press(Offset at) => _press(at, pitch, scrubbing: false);
    void scrub(Offset at) => _press(at, pitch, scrubbing: true);
    if (widget.inDrawer) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (details) => press(details.localPosition),
        onTapUp: (_) => _release(),
        onTapCancel: _release,
        onVerticalDragStart: (details) => scrub(details.localPosition),
        onVerticalDragUpdate: (details) => scrub(details.localPosition),
        onVerticalDragEnd: (_) => _release(),
        child: ticks,
      );
    }
    void primary(PointerEvent event, void Function(Offset at) act) {
      if (event.buttons & kPrimaryButton != 0) act(event.localPosition);
    }

    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (event) => primary(event, press),
      onPointerMove: (event) => primary(event, scrub),
      onPointerUp: (_) => _release(),
      onPointerCancel: (_) => _release(),
      child: ticks,
    );
  }

  @override
  Widget build(BuildContext context) {
    final chapters = widget.chapters;
    if (chapters.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      width: ChapterRail.width,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final room = constraints.maxHeight - _pad * 2;
          final pitch = (room / chapters.length).clamp(_minPitch, _pitch);
          return Center(
            child: _pressable(
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (i, chapter) in chapters.indexed)
                    _Tick(
                      label: widget.inDrawer
                          ? _labels.putIfAbsent(i, GlobalKey.new)
                          : null,
                      chapter: chapter,
                      index: i,
                      current: widget.current,
                      height: pitch,
                    ),
                ],
              ),
              pitch,
            ),
          );
        },
      ),
    );
  }
}

class _Tick extends StatefulWidget {
  const _Tick({
    required this.label,
    required this.chapter,
    required this.index,
    required this.current,
    required this.height,
  });

  /// Its tooltip's key where the rail shows and hides that; null where a
  /// hover does.
  final GlobalKey<TooltipState>? label;
  final Chapter chapter;
  final int index;

  /// Listened to by each tick, so a chapter change rebuilds the two whose
  /// selection flips rather than the whole rail, mid-scroll.
  final ValueListenable<int?> current;

  /// The rail's pitch: every tick is the same height, which is what lets the
  /// rail find the one under a pointer by arithmetic.
  final double height;

  @override
  State<_Tick> createState() => _TickState();
}

class _TickState extends State<_Tick> {
  bool _hovered = false;
  late bool _selected = _isSelected;

  bool get _isSelected => widget.current.value == widget.index;

  @override
  void initState() {
    super.initState();
    widget.current.addListener(_select);
  }

  @override
  void didUpdateWidget(_Tick old) {
    super.didUpdateWidget(old);
    if (old.current != widget.current) {
      old.current.removeListener(_select);
      widget.current.addListener(_select);
    }
    _selected = _isSelected;
  }

  @override
  void dispose() {
    widget.current.removeListener(_select);
    super.dispose();
  }

  void _select() {
    if (_isSelected != _selected) setState(() => _selected = _isSelected);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final chapter = widget.chapter;
    final branched = chapter.threads > 1;
    final lit = _selected || _hovered;
    final colour = _selected
        ? scheme.primary
        : scheme.onSurfaceVariant.withValues(alpha: _hovered ? 0.9 : 0.45);
    return Tooltip(
      key: widget.label,
      triggerMode: widget.label == null ? null : TooltipTriggerMode.manual,
      message: branched
          ? context.tr.view.previewNThreadsBranchHere(
              n: chapter.threads,
              preview: chapter.preview,
            )
          : chapter.preview,
      waitDuration: const Duration(milliseconds: 300),
      preferBelow: false,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: SizedBox(
          height: widget.height,
          child: Row(
            children: [
              // The fork sits left of the tick, towards the conversation,
              // so the ticks themselves stay in one straight line.
              SizedBox(
                width: 20,
                child: branched
                    ? Icon(
                        Icons.call_split,
                        key: const ValueKey("branched"),
                        size: math.min(13, widget.height),
                        color: colour,
                      )
                    : null,
              ),
              AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                width: lit ? 22 : 14,
                height: _selected ? 3 : 2,
                decoration: BoxDecoration(
                  color: colour,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
