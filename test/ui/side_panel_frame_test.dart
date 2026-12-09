import "package:entoli_core/view/widgets/page_bar.dart";
import "package:entoli_core/view/widgets/side_panel_frame.dart";
import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  // See "As pages" in lib/ui/widgets/AGENTS.md.
  testWidgets("a narrow window's pages paint from their own origin", (
    tester,
  ) async {
    final offsets = <Offset>[];
    await _openContent(tester, offsets);

    expect(offsets, isNotEmpty);
    expect(offsets.toSet(), {Offset.zero});
  });

  testWidgets("a narrow window's pages are opaque mid-transition", (
    tester,
  ) async {
    await _openContent(tester, []);

    for (final page in ["open", "content"]) {
      final paper = find
          .ancestor(
            of: find.text(page),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Material && widget.type == MaterialType.canvas,
            ),
          )
          .first;
      // The nearest transition is the page's own, the route's being above.
      final transition = find
          .ancestor(of: find.text(page), matching: find.byType(_OffsetProbe))
          .first;
      expect(
        find.descendant(of: transition, matching: paper),
        findsOneWidget,
        reason: "$page is painted on paper inside its transition",
      );
      expect(tester.widget<Material>(paper).color!.a, 1);
    }
  });
}

/// A narrow frame, its content halfway through being pushed over the panel
/// by a transition noting where it paints into [offsets].
Future<void> _openContent(WidgetTester tester, List<Offset> offsets) async {
  tester.view
    ..physicalSize = const Size(500, 800)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  var shown = false;
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(
        pageTransitionsTheme: PageTransitionsTheme(
          builders: {
            for (final platform in TargetPlatform.values)
              platform: _Recording(offsets),
          },
        ),
      ),
      home: StatefulBuilder(
        builder: (context, setState) => SidePanelFrame(
          narrow: SidePanelNarrow.page,
          contentShown: shown,
          onHideContent: () => setState(() => shown = false),
          bar: (_) => const PageBar(title: "Frame"),
          panel: TextButton(
            onPressed: () => setState(() => shown = true),
            child: const Text("open"),
          ),
          child: const Text("content"),
        ),
      ),
    ),
  );
  await tester.tap(find.text("open"));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

/// A transition that notes the offset it is painted at.
class _Recording extends PageTransitionsBuilder {
  const _Recording(this.offsets);

  final List<Offset> offsets;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => _OffsetProbe(offsets: offsets, child: child);
}

class _OffsetProbe extends SingleChildRenderObjectWidget {
  const _OffsetProbe({required this.offsets, super.child});

  final List<Offset> offsets;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderOffsetProbe(offsets);
}

class _RenderOffsetProbe extends RenderProxyBox {
  _RenderOffsetProbe(this.offsets);

  final List<Offset> offsets;

  @override
  void paint(PaintingContext context, Offset offset) {
    offsets.add(offset);
    super.paint(context, offset);
  }
}
