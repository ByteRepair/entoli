import "package:flutter/widgets.dart";

/// The [TutorialAnchor]s currently on screen, by id. The guide asks it where
/// the widget a step points at is.
abstract final class TutorialAnchors {
  static final _keys = <String, GlobalKey>{};
  static final _listeners = <void Function()>{};

  /// The id's box in global coordinates, or null while no such anchor is
  /// mounted.
  static Rect? globalRectOf(String id) {
    final box = _keys[id]?.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize || !box.attached) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  /// The id's element, or null while no such anchor is mounted; the guide asks
  /// it whether a focused widget sits inside the anchor.
  static BuildContext? contextOf(String id) => _keys[id]?.currentContext;

  /// Called when an anchor arrives or leaves, so a guide waiting for one can
  /// place itself.
  static void addListener(void Function() listener) => _listeners.add(listener);

  static void removeListener(void Function() listener) =>
      _listeners.remove(listener);

  static void _register(String id, GlobalKey key) {
    _keys[id] = key;
    _notify();
  }

  static void _unregister(String id, GlobalKey key) {
    if (_keys[id] != key) return;
    _keys.remove(id);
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
  const TutorialAnchor({super.key, required this.id, required this.child});

  final String id;
  final Widget child;

  @override
  State<TutorialAnchor> createState() => _TutorialAnchorState();
}

class _TutorialAnchorState extends State<TutorialAnchor> {
  final _key = GlobalKey();

  @override
  void initState() {
    super.initState();
    TutorialAnchors._register(widget.id, _key);
  }

  @override
  void didUpdateWidget(covariant TutorialAnchor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id) {
      TutorialAnchors._unregister(oldWidget.id, _key);
      TutorialAnchors._register(widget.id, _key);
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
