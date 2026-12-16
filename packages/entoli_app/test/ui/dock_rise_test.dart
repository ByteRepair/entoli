import "package:entoli_app/ui/voice/widgets/dock_rise.dart";
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  Widget page({required bool voice, bool motion = true}) => MaterialApp(
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: !motion),
        child: Align(
          alignment: Alignment.bottomCenter,
          child: DockRise(
            voice: voice,
            child: SizedBox(
              height: 100,
              child: Text(voice ? "dock" : "composer"),
            ),
          ),
        ),
      ),
    ),
  );

  testWidgets("the dock rises in as the composer sinks out", (tester) async {
    await tester.pumpWidget(page(voice: false));
    expect(tester.getSize(find.byType(DockRise)).height, 100);

    await tester.pumpWidget(page(voice: true));
    await tester.pump(const Duration(milliseconds: 100));
    // Part-way: both are there, the dock not yet at its height.
    expect(find.text("composer"), findsOneWidget);
    expect(
      tester.getSize(find.byType(SizeTransition).last).height,
      inExclusiveRange(0, 100),
    );

    await tester.pumpAndSettle();
    expect(find.text("composer"), findsNothing);
    expect(find.text("dock"), findsOneWidget);
    expect(tester.getSize(find.byType(DockRise)).height, 100);
  });

  testWidgets("with motion off, one replaces the other at once", (
    tester,
  ) async {
    await tester.pumpWidget(page(voice: false, motion: false));
    await tester.pumpWidget(page(voice: true, motion: false));
    await tester.pump();

    expect(find.text("composer"), findsNothing);
    expect(find.text("dock"), findsOneWidget);
  });
}
