import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_app/ui/widgets/enabled_rows.dart";
import "package:entoli_app/ui/widgets/resettable_field.dart";

import "../../harness.dart";

void main() {
  Future<void> pump(WidgetTester tester, Widget rows) =>
      tester.pumpWidget(MaterialApp(home: Scaffold(body: rows)));

  Widget slider() => ResettableSlider(
    label: "Compact at",
    value: 90,
    stops: const [50, 75, 90],
    onChanged: (_) {},
    reset: Reset(to: const NamedTarget("75%"), restore: () {}),
  );

  bool sliderLive(WidgetTester tester) =>
      tester.widget<Slider>(find.byType(Slider)).onChanged != null;

  bool resetLive(WidgetTester tester) =>
      enabled(tester, find.byType(IconButton));

  // The reset stays: it is how a changed advanced row leaves the page.
  testWidgets("a control goes dead under rows turned off, its reset does not", (
    tester,
  ) async {
    await pump(tester, slider());
    expect((sliderLive(tester), resetLive(tester)), (true, true));

    await pump(tester, EnabledRows(enabled: false, child: slider()));
    expect((sliderLive(tester), resetLive(tester)), (false, true));
  });

  testWidgets("an inner one cannot turn back on what an outer one turned off", (
    tester,
  ) async {
    await pump(
      tester,
      EnabledRows(
        enabled: false,
        child: EnabledRows(enabled: true, child: slider()),
      ),
    );
    expect(sliderLive(tester), isFalse);
  });
}
