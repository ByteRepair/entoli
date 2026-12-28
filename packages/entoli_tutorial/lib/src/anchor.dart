import "package:flutter/widgets.dart";

/// An anchor's box and the radius of its corners, in whatever coordinates the
/// caller asks for: what the guide places itself off and what an interactive
/// step leaves lit.
typedef TutorialBox = ({Rect rect, double radius});

/// The [TutorialAnchor]s currently on screen, by id. The guide asks it where
/// the widget a step points at is.
abstract final class TutorialAnchors {
  static final _keys = <String, GlobalKey>{};
  static final _radii = <String, double>{};
  static final _listeners = <void Function()>{};

  /// The id's box in global coordinates, or null while no such anchor is
  /// mounted.
  static TutorialBox? boxOf(String id) {
    final box = _keys[id]?.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize || !box.attached) return null;
    return (
      rect: box.localToGlobal(Offset.zero) & box.size,
      radius: _radii[id] ?? 0,
    );
  }

  /// The id's element, or null while no such anchor is mounted; the guide asks
  /// it whether a focused widget sits inside the anchor.
  static BuildContext? contextOf(String id) => _keys[id]?.currentContext;

  /// Called when an anchor arrives or leaves, so a guide waiting for one can
  /// place itself.
  static void addListener(void Function() listener) => _listeners.add(listener);

  static void removeListener(void Function() listener) =>
      _listeners.remove(listener);

  static void _register(String id, GlobalKey key, double radius) {
    _keys[id] = key;
    _radii[id] = radius;
    _notify();
  }

  static void _unregister(String id, GlobalKey key) {
    if (_keys[id] != key) return;
    _keys.remove(id);
    _radii.remove(id);
    _notify();
  }

  static void _notify() {
    for (final listener in List.of(_listeners)) {
      listener();
    }
  }
}

/// Marks [child] as the widget a tutorial step can anchor its guide window to.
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
