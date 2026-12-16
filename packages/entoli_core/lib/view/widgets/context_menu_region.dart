import "dart:async";

import "package:flutter/gestures.dart";
import "package:flutter/material.dart";
import "package:flutter/services.dart";

import "anchored_menu.dart";

/// A [child] whose menu opens on a right-click, a held finger or stylus, a
/// screen reader's long press, or the Menu key or Shift+F10 while focus is
/// inside it. A pointer opens it where it landed, the rest over the middle.
/// A held mouse button does nothing: the mouse has right-click. The child
/// reads as one node to a screen reader, so it is a row, not a list of them.
class ContextMenuRegion<T> extends StatelessWidget {
  const ContextMenuRegion({
    super.key,
    required this.items,
    required this.onSelected,
    required this.child,
    this.constraints,
  });

  /// Null for no menu.
  final List<PopupMenuEntry<T>>? items;

  /// Run once the menu has closed, while the region is still mounted.
  final FutureOr<void> Function(T) onSelected;

  final Widget child;

  /// How wide the menu may be, where its items need more than the usual.
  final BoxConstraints? constraints;

  @override
  Widget build(BuildContext context) {
    final items = this.items;
    if (items == null) return child;
    void open([Offset? at]) => unawaited(_open(context, items, at));
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.contextMenu): open,
        const SingleActivator(LogicalKeyboardKey.f10, shift: true): open,
      },
      // Merged so the action lands on the child's own node rather than the
      // one above it; and the detector's own action would pass no position.
      child: MergeSemantics(
        child: Semantics(
          onLongPress: open,
          child: GestureDetector(
            onSecondaryTapUp: (details) => open(details.globalPosition),
            // Its own detector, since `supportedDevices` would keep the mouse's
            // right-click out too.
            child: GestureDetector(
              excludeFromSemantics: true,
              supportedDevices: const {
                PointerDeviceKind.touch,
                PointerDeviceKind.stylus,
              },
              onLongPressStart: (details) {
                Feedback.forLongPress(context);
                open(details.globalPosition);
              },
              child: child,
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _open(
    BuildContext context,
    List<PopupMenuEntry<T>> items,
    Offset? at,
  ) async {
    at ??= _middleOf(context);
    final picked = await showMenuAt<T>(
      context,
      at,
      items,
      constraints: constraints,
    );
    if (picked != null && context.mounted) await onSelected(picked);
  }

  static Offset _middleOf(BuildContext context) {
    final box = context.findRenderObject()! as RenderBox;
    return box.localToGlobal(box.size.center(Offset.zero));
  }
}
