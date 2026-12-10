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
/// prompt. One handler over the whole rail ([_Handling]) rather than one per
/// tick, because a pointer stays with the widget it went down on, and a tick's
/// own would never hear the drag reach the next one. The rail does not
/// scroll — a drag on it is a scrub — so ticks close up to fit when there are
/// more than its height holds at their usual pitch.
class ChapterRail extends StatefulWidget {
  const ChapterRail({
    super.key,
    required this.chapters,
    required this.current,
    required this.onSelect,
  }) : _inDrawer = false;

  /// In an [EdgeDrawer], under a finger: a sideways swipe is the drawer's, and
  /// a press says which prompt it is on, as a hover would.
  const ChapterRail.inDrawer({
    super.key,
    required this.chapters,
    required this.current,
    required this.onSelect,
  }) : _inDrawer = true;

  /// The width it needs beside the column.
  static const double width = 56;

  final List<Chapter> chapters;

  /// Which chapter is in view. A notifier so the scroll redraws the rail and
  /// nothing else.
  final ValueListenable<int?> current;

  /// Go to chapter [index]. [scrubbing] is a move during a press rather than
  /// the press itself, which wants to land at once rather than animate.
  final void Function(int index, {required bool scrubbing}) onSelect;

  final bool _inDrawer;

  @override
  State<ChapterRail> createState() => _ChapterRailState();
}

class _ChapterRailState extends State<ChapterRail> {
  static const _pitch = 18.0;
  static const _minPitch = 4.0;
  static const _pad = 16.0;

  /// The tick the press is on, so a move within it selects nothing again.
  int? _pressed;

  late final _Handling _handling = widget._inDrawer
      ? _DrawerHandling()
      : _MarginHandling();

  int _at(double y, double pitch) =>
      (y / pitch).floor().clamp(0, widget.chapters.length - 1);

  void _press(int index, {required bool scrubbing}) {
    if (scrubbing && index == _pressed) return;
    _pressed = index;
    _handling.pressed(index);
    widget.onSelect(index, scrubbing: scrubbing);
  }

  void _release() {
    _pressed = null;
    _handling.released();
  }

  @override
  Widget build(BuildContext context) {
    final chapters = widget.chapters;
    return SizedBox(
      width: ChapterRail.width,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final room = constraints.maxHeight - _pad * 2;
          final pitch = (room / chapters.length).clamp(_minPitch, _pitch);
          return Center(
            child: _handling.over(
              press: (y) => _press(_at(y, pitch), scrubbing: false),
              scrub: (y) => _press(_at(y, pitch), scrubbing: true),
              release: _release,
              ticks: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (i, chapter) in chapters.indexed)
                    _Tick(
                      tooltip: _handling.tooltip(i),
                      chapter: chapter,
                      index: i,
                      current: widget.current,
                      height: pitch,
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// How the rail is pressed, and what says which prompt a press is on.
abstract class _Handling {
  /// [ticks], pressed, scrubbed along and let go of at a height down them.
  Widget over({
    required Widget ticks,
    required ValueChanged<double> press,
    required ValueChanged<double> scrub,
    required VoidCallback release,
  });

  void pressed(int index);

  void released();

  /// The key of a tick's tooltip, where this shows it.
  GlobalKey<TooltipState>? tooltip(int index);
}

/// Beside the column: a press selects on the way down, and a hover says what
/// it would select.
class _MarginHandling implements _Handling {
  @override
  Widget over({
    required Widget ticks,
    required ValueChanged<double> press,
    required ValueChanged<double> scrub,
    required VoidCallback release,
  }) {
    void primary(PointerEvent event, ValueChanged<double> act) {
      if (event.buttons & kPrimaryButton != 0) act(event.localPosition.dy);
    }

    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (event) => primary(event, press),
      onPointerMove: (event) => primary(event, scrub),
      onPointerUp: (_) => release(),
      onPointerCancel: (_) => release(),
      child: ticks,
    );
  }

  @override
  void pressed(int index) {}

  @override
  void released() {}

  @override
  Null tooltip(int index) => null;
}

/// In a drawer: a press selects once it is not the swipe that closes it, and
/// shows the tooltip a finger has no hover to show.
class _DrawerHandling implements _Handling {
  final _tooltips = <int, GlobalKey<TooltipState>>{};

  @override
  Widget over({
    required Widget ticks,
    required ValueChanged<double> press,
    required ValueChanged<double> scrub,
    required VoidCallback release,
  }) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTapDown: (details) => press(details.localPosition.dy),
    onTapUp: (_) => release(),
    onTapCancel: release,
    onVerticalDragStart: (details) => scrub(details.localPosition.dy),
    onVerticalDragUpdate: (details) => scrub(details.localPosition.dy),
    onVerticalDragEnd: (_) => release(),
    child: ticks,
  );

  @override
  void pressed(int index) {
    Tooltip.dismissAllToolTips();
    _tooltips[index]?.currentState?.ensureTooltipVisible();
  }

  @override
  void released() => Tooltip.dismissAllToolTips();

  @override
  GlobalKey<TooltipState> tooltip(int index) =>
      _tooltips.putIfAbsent(index, GlobalKey.new);
}

class _Tick extends StatefulWidget {
  const _Tick({
    required this.tooltip,
    required this.chapter,
    required this.index,
    required this.current,
    required this.height,
  });

  /// Its tooltip's key where the rail shows and hides that; null where a
  /// hover does.
  final GlobalKey<TooltipState>? tooltip;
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
      key: widget.tooltip,
      triggerMode: widget.tooltip == null ? null : TooltipTriggerMode.manual,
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
