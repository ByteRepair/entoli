/// A region of the page that floating UI can anchor to by id.
library;

import "dart:math" as math;

import "package:flutter/rendering.dart";
import "package:flutter/widgets.dart";

/// An anchor's box and the radius of its corners, in whatever coordinates the
/// caller asks for: what floating UI places itself off, and the shape of the
/// hole cut over it.
typedef AnchorBox = ({Rect rect, double radius});

/// An anchor on screen: its element and the radius it asked for.
typedef _Mark = ({BuildContext context, double radius});

/// The [Anchor]s currently on screen, by id. Floating UI asks it where
/// the widget it points at is.
abstract final class Anchors {
  static final _marks = <String, List<_Mark>>{};
  static final _listeners = <void Function()>{};

  /// Whether anything is watching the anchors, so an anchor needs to report
  /// nothing while nothing listens.
  static bool get hasListeners => _listeners.isNotEmpty;

  /// The id's box in global coordinates, or null while no such anchor is
  /// mounted. Several anchors may carry one id — the entries of the composer's
  /// menu do — and the box is the one that covers them all.
  static AnchorBox? boxOf(String id) {
    final marks = _marks[id];
    if (marks == null) return null;
    Rect? whole;
    var radius = 0.0;
    for (final mark in marks) {
      final rect = _rectOf(mark.context);
      if (rect == null) continue;
      whole = whole == null ? rect : whole.expandToInclude(rect);
      radius = math.max(radius, mark.radius);
    }
    return whole == null ? null : (rect: whole, radius: radius);
  }

  /// The element's box in global coordinates, or null while it has none.
  static Rect? _rectOf(BuildContext context) {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize || !box.attached) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  /// The id's element, or null while no such anchor is mounted; a caller asks
  /// it whether a focused widget sits inside the anchor.
  static BuildContext? contextOf(String id) => _marks[id]?.firstOrNull?.context;

  /// Called when an anchor arrives, leaves, or moves, so a listener waiting
  /// for one can place itself beside it.
  static void addListener(void Function() listener) => _listeners.add(listener);

  static void removeListener(void Function() listener) =>
      _listeners.remove(listener);

  static void _register(String id, BuildContext context, double radius) {
    final marks = _marks.putIfAbsent(id, () => []);
    final at = marks.indexWhere((mark) => identical(mark.context, context));
    if (at != -1) {
      if (marks[at].radius == radius) return;
      marks[at] = (context: context, radius: radius);
    } else {
      marks.add((context: context, radius: radius));
    }
    _notify();
  }

  static void _unregister(String id, BuildContext context) {
    final marks = _marks[id];
    if (marks == null) return;
    final before = marks.length;
    marks.removeWhere((mark) => identical(mark.context, context));
    if (marks.length == before) return;
    if (marks.isEmpty) _marks.remove(id);
    _notify();
  }

  static void _notify() {
    for (final listener in List.of(_listeners)) {
      listener();
    }
  }
}

/// Marks [child] as a region floating UI can anchor to by [id].
///
/// An id may be carried by more than one anchor: its box is then the box that
/// covers them all, which is how floating UI points at a whole menu rather than
/// one of its entries. An anchor that changes size or place while something
/// watches says so, so a composer growing as the user types moves its hole
/// with it.
class Anchor extends StatefulWidget {
  const Anchor({
    super.key,
    required this.id,
    required this.child,
    this.radius = 0,
  });

  final String id;
  final Widget child;

  /// The corner radius of the hole cut over this anchor, so it reads as the
  /// widget it is: a card's corners, or past half the box, a pill or a
  /// circle.
  final double radius;

  @override
  State<Anchor> createState() => _AnchorState();
}

class _AnchorState extends State<Anchor> {
  /// The box last reported, so a relayout that kept the anchor where it was
  /// says nothing.
  Rect? _box;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    Anchors._register(widget.id, context, widget.radius);
  }

  @override
  void didUpdateWidget(covariant Anchor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id) {
      Anchors._unregister(oldWidget.id, context);
    }
    Anchors._register(widget.id, context, widget.radius);
    _check();
  }

  @override
  void dispose() {
    Anchors._unregister(widget.id, context);
    super.dispose();
  }

  /// Tells the listeners where this anchor is now, once the frame has laid out.
  void _check() {
    if (_checking || !Anchors.hasListeners) return;
    _checking = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checking = false;
      if (!mounted) return;
      final rect = Anchors._rectOf(context);
      if (rect == null || rect == _box) return;
      _box = rect;
      Anchors._notify();
    });
  }

  @override
  Widget build(BuildContext context) =>
      _AnchorLayout(onLayout: _check, child: widget.child);
}

/// Tells its anchor when it has been laid out, so a size that changed inside
/// it — a message box growing a line — is measured again.
class _AnchorLayout extends SingleChildRenderObjectWidget {
  const _AnchorLayout({required this.onLayout, super.child});

  final VoidCallback onLayout;

  @override
  _RenderAnchorLayout createRenderObject(BuildContext context) =>
      _RenderAnchorLayout(onLayout);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderAnchorLayout renderObject,
  ) {
    renderObject.onLayout = onLayout;
  }
}

class _RenderAnchorLayout extends RenderProxyBox {
  _RenderAnchorLayout(this.onLayout);

  VoidCallback onLayout;

  @override
  void performLayout() {
    super.performLayout();
    onLayout();
  }
}
