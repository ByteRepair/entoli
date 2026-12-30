import "package:flutter/material.dart";
import "package:flutter/rendering.dart";

import "../../../transcript/find.dart" show findNeedle, findOccurrences;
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
    final color = Theme.of(context).colorScheme.primary;
    // An unchanged query keeps its rects: a streamed reply's paragraphs
    // repaint through their own layout, not through this rebuild.
    if (renderObject.query == query &&
        renderObject.active == active &&
        renderObject.color == color) {
      return;
    }
    renderObject
      ..query = query
      ..active = active
      ..color = color
      .._measured = false
      ..markNeedsPaint();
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

  /// Every box painted for the last measurement, in this render object's
  /// coordinates, and whether it is the picked occurrence's.
  List<(Rect, bool)> _marks = const [];
  Rect? _activeRect;

  /// Whether [_marks] are for the current query, pick and layout: a repaint
  /// that changes none of them draws the same boxes again.
  bool _measured = false;

  /// Every highlighted occurrence, in global coordinates.
  List<Rect> get highlightRects {
    if (_marks.isEmpty) return const [];
    final transform = getTransformTo(null);
    return [
      for (final (rect, _) in _marks)
        MatrixUtils.transformRect(transform, rect),
    ];
  }

  /// The picked-out occurrence, in global coordinates; null where none is
  /// being drawn, or where this has not been laid out since the query or the
  /// pick changed.
  ///
  /// Measured off the layout when the paint that would have measured it has
  /// not run yet: a row the list has built in its cache area is laid out to
  /// size the scrollbar and placed, but may not be drawn, and its words are
  /// already where they belong. Nothing under it may be waiting on a layout,
  /// which only a debug build can tell (Flutter's `debugNeedsLayout` is false
  /// in a release one); `hasSize` holds in either.
  Rect? get activeRect {
    if (!_measured && !_laidOut) return null;
    if (!_measured) _measure();
    return switch (_activeRect) {
      final rect? => MatrixUtils.transformRect(getTransformTo(null), rect),
      null => null,
    };
  }

  /// Whether this and every box under it are laid out, with nothing waiting
  /// on a layout that has not run: the boxes can be read off them as they
  /// are.
  bool get _laidOut {
    if (debugNeedsLayout) return false;
    var clean = true;
    _visitBoxes((box) {
      if (box is RenderBox && (box.debugNeedsLayout || !box.hasSize)) {
        clean = false;
      }
    });
    return clean;
  }

  /// Visits each box under this one that a find reads, in draw order: all of
  /// them but the chrome drawn over the words (`FindExcluded`) and a formula,
  /// whose paragraph is TeX's placeholder rather than what it reads as. Stops
  /// at a paragraph, its words being the text and not what it draws.
  void _visitBoxes(void Function(RenderObject box) visit) {
    void walk(RenderObject child) {
      if (child is RenderFindExcluded || child is RenderSelectableFormula) {
        return;
      }
      visit(child);
      if (child is RenderParagraph) return;
      child.visitChildren(walk);
    }

    if (child case final root?) walk(root);
  }

  @override
  void performLayout() {
    final before = hasSize ? size : null;
    super.performLayout();
    // A streamed reply growing or rewrapping moves the words the boxes were
    // measured around.
    _measured = false;
    if (before != size) markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (!_measured) _measure();
    if (_marks.isNotEmpty) {
      final canvas = context.canvas;
      final brush = Paint()..color = color.withValues(alpha: 0.16);
      final picked = Paint()..color = color.withValues(alpha: 0.38);
      for (final (rect, isPicked) in _marks) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect.shift(offset), const Radius.circular(3)),
          isPicked ? picked : brush,
        );
      }
    }
    super.paint(context, offset);
  }

  void _measure() {
    final needle = findNeedle(query);
    final marks = <(Rect, bool)>[];
    Rect? picked;
    if (needle != null) {
      var ordinal = 0;
      _visitBoxes((box) {
        if (box is! RenderParagraph) return;
        final hits = findOccurrences(box.text.toPlainText(), needle);
        if (hits.isEmpty) return;
        final transform = box.getTransformTo(this);
        for (final (start, end) in hits) {
          final isPicked = ordinal == active;
          for (final textBox in box.getBoxesForSelection(
            TextSelection(baseOffset: start, extentOffset: end),
          )) {
            final rect = MatrixUtils.transformRect(transform, textBox.toRect());
            marks.add((rect, isPicked));
            if (isPicked) picked ??= rect;
          }
          ordinal++;
        }
      });
    }
    _marks = marks;
    _activeRect = picked;
    // Last, so a measurement that throws is tried again rather than kept as
    // the answer.
    _measured = true;
  }
}
