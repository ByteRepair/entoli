import "package:entoli_app/ui/voice/widgets/dock_rise.dart";
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  // Keyed as the chat page keys its composer: two of them at once throws.
  final composer = GlobalKey();

  Widget page({required bool voice, bool motion = true}) => MaterialApp(
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: !motion),
        child: Align(
          alignment: Alignment.bottomCenter,
          child: DockRise(
            dock: voice
                ? const SizedBox(height: 100, child: Text("dock"))
                : null,
            child: SizedBox(
              key: composer,
              height: 100,
              child: const Text("composer"),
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

  testWidgets("ended while it rises, the dock sinks from where it was", (
    tester,
  ) async {
    await tester.pumpWidget(page(voice: false));
    await tester.pumpWidget(page(voice: true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    await tester.pumpWidget(page(voice: false));
    await tester.pump();
    expect(find.text("composer"), findsOneWidget);
    expect(find.text("dock"), findsOneWidget);

    await tester.pumpAndSettle();
    expect(find.text("composer"), findsOneWidget);
    expect(find.text("dock"), findsNothing);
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
