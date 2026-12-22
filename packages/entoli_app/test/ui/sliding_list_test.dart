import "package:entoli_app/ui/sidebar/sliding_list.dart";
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  SlidingItem row(String id, {List<String>? taps}) => SlidingItem(
    key: ValueKey(id),
    builder: (_) => SizedBox(
      height: 40,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => taps?.add(id),
        child: Align(alignment: Alignment.topLeft, child: Text(id)),
      ),
    ),
  );

  Widget page(List<String> ids, {bool motion = true, List<String>? taps}) =>
      MaterialApp(
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: !motion),
            child: Scaffold(
              body: CustomScrollView(
                slivers: [
                  SlidingList(
                    items: [for (final id in ids) row(id, taps: taps)],
                  ),
                ],
              ),
            ),
          ),
        ),
      );

  testWidgets("a row that moved is painted at its old place, then slides up", (
    tester,
  ) async {
    await tester.pumpWidget(page(["a", "b"]));
    final oldTop = tester.getTopLeft(find.text("b")).dy;

    await tester.pumpWidget(page(["b", "a"]));
    expect(tester.getTopLeft(find.text("b")).dy, oldTop);

    // The animation starts once that frame is painted; the next frame is its
    // first tick.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 110));
    expect(tester.getTopLeft(find.text("b")).dy, inExclusiveRange(0, oldTop));

    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text("b")).dy, 0);
    expect(tester.getTopLeft(find.text("a")).dy, oldTop);
  });

  testWidgets("a sliding row answers a tap where it is drawn", (tester) async {
    final taps = <String>[];
    await tester.pumpWidget(page(["a", "b"], taps: taps));
    final oldTop = tester.getTopLeft(find.text("b")).dy;

    await tester.pumpWidget(page(["b", "a"], taps: taps));
    await tester.tapAt(Offset(100, oldTop + 20));

    expect(taps, ["b"]);
  });

  testWidgets("rows that only came or went snap", (tester) async {
    await tester.pumpWidget(page(["a", "b", "c"]));
    final oldTop = tester.getTopLeft(find.text("c")).dy;

    // b filtered out: what is left is in the order it was.
    await tester.pumpWidget(page(["a", "c"]));
    expect(tester.getTopLeft(find.text("c")).dy, oldTop - 40);
    expect(tester.getTopLeft(find.text("a")).dy, 0);
  });

  testWidgets("takes no time where the platform asks for no animation", (
    tester,
  ) async {
    await tester.pumpWidget(page(["a", "b"], motion: false));
    final oldTop = tester.getTopLeft(find.text("b")).dy;

    await tester.pumpWidget(page(["b", "a"], motion: false));
    expect(tester.getTopLeft(find.text("b")).dy, 0);
    expect(tester.getTopLeft(find.text("a")).dy, oldTop);
  });
}
