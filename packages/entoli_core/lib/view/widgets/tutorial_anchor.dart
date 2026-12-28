/// A widget a guided tutorial can anchor its guide window to.
library;

import "dart:math" as math;

import "package:flutter/rendering.dart";
import "package:flutter/widgets.dart";

/// An anchor's box and the radius of its corners, in whatever coordinates the
/// caller asks for: what the guide places itself off and what a step leaves
/// lit.
typedef TutorialBox = ({Rect rect, double radius});

/// An anchor on screen: its element and the radius it asked for.
typedef _Mark = ({BuildContext context, double radius});

/// The [TutorialAnchor]s currently on screen, by id. The guide asks it where
/// the widget a step points at is.
abstract final class TutorialAnchors {
  static final _marks = <String, List<_Mark>>{};
  static final _listeners = <void Function()>{};

  /// Whether anything is watching the anchors, so an anchor needs to report
  /// nothing while no guide is up.
  static bool get hasListeners => _listeners.isNotEmpty;

  /// The id's box in global coordinates, or null while no such anchor is
  /// mounted. Several anchors may carry one id — the entries of the composer's
  /// menu do — and the box is the one that covers them all.
  static TutorialBox? boxOf(String id) {
    final marks = _marks[id];
    if (marks == null) return null;
    Rect? whole;
    var radius = 0.0;
    for (final mark in marks) {
      final box = mark.context.findRenderObject();
      if (box is! RenderBox || !box.hasSize || !box.attached) continue;
      final rect = box.localToGlobal(Offset.zero) & box.size;
      whole = whole == null ? rect : whole.expandToInclude(rect);
      radius = math.max(radius, mark.radius);
    }
    return whole == null ? null : (rect: whole, radius: radius);
  }

  /// The id's element, or null while no such anchor is mounted; the guide asks
  /// it whether a focused widget sits inside the anchor.
  static BuildContext? contextOf(String id) => _marks[id]?.firstOrNull?.context;

  /// Called when an anchor arrives, leaves, or moves, so a guide waiting for
  /// one can place itself.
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

/// Marks [child] as a widget a step can anchor its guide window to.
///
/// An id may be carried by more than one anchor: its box is then the box that
/// covers them all, which is how a step points at a whole menu rather than one
/// of its entries. An anchor that changes size or place while a guide is up
/// says so, so a composer growing as the user types moves its hole with it.
class TutorialAnchor extends StatefulWidget {
  const TutorialAnchor({
    super.key,
    required this.id,
    required this.child,
    this.radius = 0,
  });

  final String id;
  final Widget child;

  /// The corner radius of the box a step leaves lit over this anchor, so the
  /// hole cut for it reads as the widget it is: a card's corners, or past half
  /// the box, a pill or a circle.
  final double radius;

  @override
  State<TutorialAnchor> createState() => _TutorialAnchorState();
}

class _TutorialAnchorState extends State<TutorialAnchor> {
  /// The box last reported, so a relayout that kept the anchor where it was
  /// says nothing.
  Rect? _box;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    TutorialAnchors._register(widget.id, context, widget.radius);
  }

  @override
  void didUpdateWidget(covariant TutorialAnchor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id) {
      TutorialAnchors._unregister(oldWidget.id, context);
      TutorialAnchors._register(widget.id, context, widget.radius);
    } else if (oldWidget.radius != widget.radius) {
      TutorialAnchors._register(widget.id, context, widget.radius);
    } else {
      _check();
    }
  }

  @override
  void dispose() {
    TutorialAnchors._unregister(widget.id, context);
    super.dispose();
  }

  /// Tells the guide where this anchor is now, once the frame has laid out.
  void _check() {
    if (_checking || !TutorialAnchors.hasListeners) return;
    _checking = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checking = false;
      if (!mounted) return;
      final box = context.findRenderObject();
      if (box is! RenderBox || !box.hasSize || !box.attached) return;
      final rect = box.localToGlobal(Offset.zero) & box.size;
      if (rect == _box) return;
      _box = rect;
      TutorialAnchors._notify();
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
