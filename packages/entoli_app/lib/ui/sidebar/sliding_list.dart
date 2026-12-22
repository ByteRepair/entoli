import "package:flutter/foundation.dart";
import "package:flutter/rendering.dart";
import "package:flutter/scheduler.dart";
import "package:flutter/widgets.dart";

/// How long a row takes to reach its new place.
const _slideTime = Duration(milliseconds: 220);

/// One row of a [SlidingList]: [key] is how the list knows the same row across
/// a reorder, and [builder] builds what it draws, only for the rows mounted.
class SlidingItem {
  const SlidingItem({required this.key, required this.builder});

  final Key key;
  final WidgetBuilder builder;
}

/// A sliver list whose rows slide from where they were to where they now sit
/// when their order changes, matched across the change by [SlidingItem.key].
///
/// Rows that only arrived or left do not move anything: their going is a snap.
/// Only the frame a reorder is laid out in slides; a row scrolled into view
/// later snaps, rather than flying in from an offset it last held on screen.
class SlidingList extends StatefulWidget {
  const SlidingList({super.key, required this.items});

  final List<SlidingItem> items;

  @override
  State<SlidingList> createState() => _SlidingListState();
}

class _SlidingListState extends State<SlidingList> {
  final _motion = _OrderMotion();

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    _motion.hear([for (final item in items) item.key]);
    final indexOfKey = {for (var i = 0; i < items.length; i++) items[i].key: i};
    final still = MediaQuery.disableAnimationsOf(context);
    final duration = still ? Duration.zero : _slideTime;
    return SliverList(
      delegate: SliverChildBuilderDelegate(
        (context, i) => _SlidingRow(
          key: items[i].key,
          index: i,
          motion: _motion,
          duration: duration,
          child: items[i].builder(context),
        ),
        childCount: items.length,
        findChildIndexCallback: (key) => indexOfKey[key],
        // The row is the sliver's own child, so the box hit testing answers to
        // is the one it slides in, not the one it was laid out in.
        addRepaintBoundaries: false,
        addSemanticIndexes: false,
      ),
    );
  }
}

/// Whether the list is in the frame its order changed in.
class _OrderMotion {
  bool settled = true;

  List<Key> _keys = const [];

  void hear(List<Key> keys) {
    if (listEquals(keys, _keys)) return;
    final before = _keys;
    _keys = keys;
    final kept = keys.toSet();
    final was = before.toSet();
    final stayed = [
      for (final key in before)
        if (kept.contains(key)) key,
    ];
    final now = [
      for (final key in keys)
        if (was.contains(key)) key,
    ];
    // Rows only came or went: what remained is in the same order, so nothing
    // moved. A filter is this.
    if (listEquals(stayed, now)) return;
    settled = false;
    SchedulerBinding.instance.addPostFrameCallback((_) => settled = true);
  }
}

/// One row of a [SlidingList], painted shifted while it eases from the place it
/// was last painted at to the place the sliver has laid it out in.
class _SlidingRow extends StatefulWidget {
  const _SlidingRow({
    super.key,
    required this.index,
    required this.motion,
    required this.duration,
    required this.child,
  });

  final int index;
  final _OrderMotion motion;
  final Duration duration;
  final Widget child;

  @override
  State<_SlidingRow> createState() => _SlidingRowState();
}

class _SlidingRowState extends State<_SlidingRow>
    with SingleTickerProviderStateMixin {
  late final _RowSlide _slide = _RowSlide(widget.motion, vsync: this)
    ..duration = widget.duration;

  @override
  void didUpdateWidget(_SlidingRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    _slide.duration = widget.duration;
    // A row that stayed at its index moved nowhere; a reorder can leave the
    // sliver's own extent unchanged, so the row it did move has to say it
    // needs painting again to learn its new place.
    if (widget.index != oldWidget.index) _slide.render?.markNeedsPaint();
  }

  @override
  void dispose() {
    _slide.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _SlideBox(
    slide: _slide,
    child: IndexedSemantics(
      index: widget.index,
      child: RepaintBoundary(child: widget.child),
    ),
  );
}

/// One row's slide: where it was last painted, how far it is painted from its
/// layout place, and the animation easing the one to the other.
class _RowSlide {
  _RowSlide(this._motion, {required TickerProvider vsync})
    : _controller = AnimationController(vsync: vsync) {
    _controller.addListener(_tick);
  }

  final _OrderMotion _motion;
  final AnimationController _controller;

  /// The render object painting this row, told to repaint as the slide moves.
  _RenderSlide? render;

  Duration duration = Duration.zero;

  double? _at;
  double _shift = 0;
  double _from = 0;
  bool _restarting = false;
  bool _disposed = false;

  double get shift => _shift;

  /// The sliver has laid the row out at [at]: the shift to paint it at.
  double place(double at) {
    final last = _at;
    _at = at;
    if (last == null || (last - at).abs() < 0.01) return _shift;
    if (_motion.settled || duration == Duration.zero) {
      _controller.stop();
      _shift = 0;
      return _shift;
    }
    _from = last + _shift - at;
    _shift = _from;
    if (!_restarting) {
      _restarting = true;
      // What is being painted now is the frame at the old place; the rest runs
      // from the next one.
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _restarting = false;
        if (_disposed) return;
        _controller.duration = duration;
        _controller.forward(from: 0);
      });
    }
    return _shift;
  }

  void _tick() {
    final eased = Curves.easeOutCubic.transform(_controller.value);
    final next = _from * (1 - eased);
    if (next == _shift) return;
    _shift = next;
    render?.markNeedsPaint();
  }

  void dispose() {
    _disposed = true;
    _controller.dispose();
  }
}

/// The row's shift, as a paint transform: the render object itself only says
/// where the sliver put the row and paints it that far from there.
class _SlideBox extends SingleChildRenderObjectWidget {
  const _SlideBox({required this.slide, super.child});

  final _RowSlide slide;

  @override
  _RenderSlide createRenderObject(BuildContext context) => _RenderSlide(slide);
}

class _RenderSlide extends RenderProxyBox {
  _RenderSlide(this._slide) {
    _slide.render = this;
  }

  final _RowSlide _slide;

  /// A layer of its own, so a slide repaints this row alone rather than the
  /// viewport over it.
  @override
  bool get isRepaintBoundary => true;

  @override
  void paint(PaintingContext context, Offset offset) {
    final at = _sliverOffset();
    if (at != null) _slide.place(at);
    super.paint(context, offset + Offset(0, _slide.shift));
  }

  /// The row's place in the sliver's own content, which does not move as the
  /// list scrolls.
  double? _sliverOffset() {
    final data = parentData;
    return data is SliverLogicalParentData ? data.layoutOffset : null;
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    transform.translateByDouble(0.0, _slide.shift, 0.0, 1.0);
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    return result.addWithPaintOffset(
      offset: Offset(0, _slide.shift),
      position: position,
      hitTest: (result, position) => super.hitTest(result, position: position),
    );
  }

  @override
  void dispose() {
    if (_slide.render == this) _slide.render = null;
    super.dispose();
  }
}
