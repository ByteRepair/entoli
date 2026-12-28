import "package:collection/collection.dart" show IterableExtension;
import "package:flutter/material.dart";
import "package:flutter/rendering.dart";

import "../../selection/selectable_formula.dart" show RenderSelectableFormula;

/// What a message draws for the open find: the query, and, for the message
/// holding the picked match, which bubble it is in and its ordinal there.
///
/// Found by drawing rather than by offsets: the painter searches the words
/// the paragraphs actually hold, so a match inside bold text, a heading or a
/// code block is found where the markdown source would spell it differently.
class FindQuery {
  const FindQuery({required this.query, this.bubble, this.active});

  final String query;

  /// Index of the bubble holding the picked match, among this message's
  /// bubbles in draw order: the message's own bubble or a steer's. Null when
  /// the picked match is in another message.
  final int? bubble;

  /// The picked match's ordinal within that bubble; null when this message
  /// has no picked match.
  final int? active;
}

/// [child] with every occurrence of [query] highlighted behind its text, and
/// occurrence [active] picked out.
class FindHighlight extends SingleChildRenderObjectWidget {
  const FindHighlight({
    super.key,
    required this.query,
    this.active,
    required super.child,
  });

  final String query;
  final int? active;

  @override
  RenderFindHighlight createRenderObject(BuildContext context) =>
      RenderFindHighlight(
        query: query,
        active: active,
        color: Theme.of(context).colorScheme.primary,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    RenderFindHighlight renderObject,
  ) {
    renderObject
      ..query = query
      ..active = active
      ..color = Theme.of(context).colorScheme.primary;
    // Even an unchanged query repaints: a reply still arriving has new words
    // in the paragraphs the rects were measured from.
    renderObject.markNeedsPaint();
  }
}

/// Marks [child] as chrome a find must not paint over: a bullet, a code
/// block's own bar.
class FindExcluded extends SingleChildRenderObjectWidget {
  const FindExcluded({super.key, required super.child});

  @override
  RenderFindExcluded createRenderObject(BuildContext context) =>
      RenderFindExcluded();
}

class RenderFindExcluded extends RenderProxyBox {}

class RenderFindHighlight extends RenderProxyBox {
  RenderFindHighlight({
    required this.query,
    required this.active,
    required this.color,
  });

  /// What to look for; set through the widget, which marks the paint.
  String query;

  /// The ordinal picked out, or null when this bubble has none.
  int? active;

  Color color;

  /// The rects painted last, in this render object's coordinates; the active
  /// one apart, so a page can bring it into view.
  List<Rect> _rects = const [];
  Rect? _activeRect;

  /// Every highlighted occurrence, in global coordinates.
  List<Rect> get highlightRects => [for (final rect in _rects) _global(rect)];

  /// The picked-out occurrence, in global coordinates; null where none is
  /// being drawn.
  Rect? get activeRect => switch (_activeRect) {
    final rect? => _global(rect),
    null => null,
  };

  Rect _global(Rect rect) =>
      MatrixUtils.transformRect(getTransformTo(null), rect);

  @override
  void performLayout() {
    final before = hasSize ? size : null;
    super.performLayout();
    // A streamed reply growing is a new size; the rects measured under the
    // old one no longer sit where the words are.
    if (before != size) markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    _paintRects(context.canvas, offset);
    super.paint(context, offset);
  }

  void _paintRects(Canvas canvas, Offset offset) {
    final needle = query.toLowerCase();
    if (needle.trim().isEmpty) {
      _rects = const [];
      _activeRect = null;
      return;
    }
    final paragraphs = <RenderParagraph>[];
    void visit(RenderObject child) {
      if (child is RenderFindExcluded || child is RenderSelectableFormula) {
        return;
      }
      if (child is RenderParagraph) {
        paragraphs.add(child);
        return;
      }
      child.visitChildren(visit);
    }

    if (child != null) child!.visitChildren(visit);
    final rects = <Rect>[];
    final pickedBoxes = <Rect>[];
    var ordinal = 0;
    for (final paragraph in paragraphs) {
      final text = paragraph.text.toPlainText().toLowerCase();
      final transform = paragraph.getTransformTo(this);
      for (var from = 0; ;) {
        final at = text.indexOf(needle, from);
        if (at < 0) break;
        final boxes = paragraph.getBoxesForSelection(
          TextSelection(baseOffset: at, extentOffset: at + needle.length),
        );
        for (final box in boxes) {
          final rect = MatrixUtils.transformRect(transform, box.toRect());
          rects.add(rect);
          if (ordinal == active) pickedBoxes.add(rect);
        }
        ordinal++;
        from = at + needle.length;
      }
    }
    _rects = rects;
    _activeRect = pickedBoxes.firstOrNull;
    final paint = Paint()..color = color.withValues(alpha: 0.16);
    final picked = Paint()..color = color.withValues(alpha: 0.38);
    void draw(Rect rect, Paint brush) => canvas.drawRRect(
      RRect.fromRectAndRadius(rect.shift(offset), const Radius.circular(3)),
      brush,
    );
    for (final rect in rects) {
      if (pickedBoxes.contains(rect)) continue;
      draw(rect, paint);
    }
    for (final rect in pickedBoxes) {
      draw(rect, picked);
    }
  }
}
