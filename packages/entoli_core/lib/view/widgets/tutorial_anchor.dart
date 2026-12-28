/// A widget a guided tutorial can anchor its guide window to.
library;

import "dart:math" as math;

import "package:flutter/widgets.dart";

/// An anchor's box and the radius of its corners, in whatever coordinates the
/// caller asks for: what the guide places itself off and what a step leaves
/// lit.
typedef TutorialBox = ({Rect rect, double radius});

class _Mark {
  const _Mark(this.key, this.radius);

  final GlobalKey key;
  final double radius;
}

/// The [TutorialAnchor]s currently on screen, by id. The guide asks it where
/// the widget a step points at is.
abstract final class TutorialAnchors {
  static final _marks = <String, List<_Mark>>{};
  static final _listeners = <void Function()>{};

  /// The id's box in global coordinates, or null while no such anchor is
  /// mounted. Several anchors may carry one id — the entries of the composer's
  /// menu do — and the box is the one that covers them all.
  static TutorialBox? boxOf(String id) {
    final marks = _marks[id];
    if (marks == null) return null;
    Rect? whole;
    var radius = 0.0;
    for (final mark in marks) {
      final box = mark.key.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.hasSize || !box.attached) continue;
      final rect = box.localToGlobal(Offset.zero) & box.size;
      whole = whole == null ? rect : whole.expandToInclude(rect);
      radius = math.max(radius, mark.radius);
    }
    return whole == null ? null : (rect: whole, radius: radius);
  }

  /// The id's element, or null while no such anchor is mounted; the guide asks
  /// it whether a focused widget sits inside the anchor.
  static BuildContext? contextOf(String id) =>
      _marks[id]?.firstOrNull?.key.currentContext;

  /// Called when an anchor arrives or leaves, so a guide waiting for one can
  /// place itself.
  static void addListener(void Function() listener) => _listeners.add(listener);

  static void removeListener(void Function() listener) =>
      _listeners.remove(listener);

  static void _register(String id, GlobalKey key, double radius) {
    final marks = _marks.putIfAbsent(id, () => []);
    final at = marks.indexWhere((mark) => mark.key == key);
    if (at != -1) {
      if (marks[at].radius == radius) return;
      marks[at] = _Mark(key, radius);
    } else {
      marks.add(_Mark(key, radius));
    }
    _notify();
  }

  static void _unregister(String id, GlobalKey key) {
    final marks = _marks[id];
    if (marks == null) return;
    final before = marks.length;
    marks.removeWhere((mark) => mark.key == key);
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
/// of its entries.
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
  final _key = GlobalKey();

  @override
  void initState() {
    super.initState();
    TutorialAnchors._register(widget.id, _key, widget.radius);
  }

  @override
  void didUpdateWidget(covariant TutorialAnchor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id) {
      TutorialAnchors._unregister(oldWidget.id, _key);
      TutorialAnchors._register(widget.id, _key, widget.radius);
    } else if (oldWidget.radius != widget.radius) {
      TutorialAnchors._register(widget.id, _key, widget.radius);
    }
  }

  @override
  void dispose() {
    TutorialAnchors._unregister(widget.id, _key);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      KeyedSubtree(key: _key, child: widget.child);
}
