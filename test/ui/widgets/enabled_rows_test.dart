import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:agent_chat/ui/widgets/enabled_rows.dart";
import "package:agent_chat/ui/widgets/resettable_field.dart";

void main() {
  Future<void> pump(WidgetTester tester, Widget rows) =>
      tester.pumpWidget(MaterialApp(home: Scaffold(body: rows)));

  Widget slider() => InheritableSlider(
    label: "Compact at",
    value: null,
    stops: const [50, 75, 90],
    inherited: 75,
    onChanged: (_) {},
  );

  bool sliderLive(WidgetTester tester) =>
      tester.widget<Slider>(find.byType(Slider)).onChanged != null;

  bool resetLive(WidgetTester tester) =>
      tester.widget<IconButton>(find.byType(IconButton)).onPressed != null;

  testWidgets("a control and its reset go dead under rows turned off", (
    tester,
  ) async {
    await pump(tester, slider());
    expect((sliderLive(tester), resetLive(tester)), (true, true));

    await pump(tester, EnabledRows(enabled: false, child: slider()));
    expect((sliderLive(tester), resetLive(tester)), (false, false));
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
