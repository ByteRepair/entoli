import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_app/ui/widgets/resettable_field.dart";

void main() {
  const stops = [5, 10, 20, 40];

  Future<void> pump(
    WidgetTester tester, {
    int value = 20,
    Reset? reset,
    ValueChanged<int>? onChanged,
    String Function(int stop)? describe,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ResettableSlider(
            label: "Max generations per round",
            value: value,
            stops: stops,
            onChanged: onChanged ?? (_) {},
            reset: reset,
            describe: describe,
          ),
        ),
      ),
    );
  }

  /// What the slider holds, read off the widget rather than the label's painted
  /// text.
  double positionOf(WidgetTester tester) =>
      tester.widget<Slider>(find.byType(Slider)).value;

  testWidgets("the track sits on the value", (tester) async {
    await pump(tester);
    // 20 is the third of four stops.
    expect(positionOf(tester), 2);

    await pump(tester, value: 40);
    expect(positionOf(tester), 3);
  });

  testWidgets("a value no stop carries reads as the nearest one", (
    tester,
  ) async {
    // 6 is a file's answer, not a stop: the slider shows 5 rather than
    // asserting.
    await pump(tester, value: 6);
    expect(positionOf(tester), 0);
  });

  test("a trailing zero is Off, and small values still snap to the first", () {
    const stops = [20, 40, 0];
    expect(ResettableSlider.snap(stops, 0), 0);
    expect(ResettableSlider.snap(stops, 5), 20);
  });

  testWidgets("the reset names what it restores and runs it", (tester) async {
    var restored = false;
    await pump(
      tester,
      value: 40,
      reset: Reset(to: const TheDefault("20"), restore: () => restored = true),
    );

    await tester.tap(find.byTooltip("Reset to the default (20)"));
    await tester.pump();
    expect(restored, isTrue);
  });

  testWidgets("no reset leaves its slot empty", (tester) async {
    await pump(tester);
    expect(find.byTooltip("Reset to the default (20)"), findsNothing);
  });

  testWidgets("describe names a stop in its label and for assistive tech", (
    tester,
  ) async {
    await pump(
      tester,
      value: 40,
      describe: (stop) => stop == 40 ? "Off" : "$stop",
    );

    final slider = tester.widget<Slider>(find.byType(Slider));
    expect(slider.label, "Off");
    expect(slider.semanticFormatterCallback!(3), "Off");
  });

  testWidgets("a drag answers the stop snapped to", (tester) async {
    int? picked;
    await pump(tester, value: 10, onChanged: (v) => picked = v);

    final track = tester.getCenter(find.byType(Slider));
    final left = tester.getTopLeft(find.byType(Slider));
    final right = tester.getTopRight(find.byType(Slider));
    // Three divisions over four stops: the far end is the last one.
    await tester.dragFrom(
      Offset(left.dx + (right.dx - left.dx) * 0.95, track.dy),
      Offset.zero,
    );
    await tester.pumpAndSettle();
    expect(picked, 40);
  });
}
