import "package:entoli_core/view/widgets/unfold.dart";
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";

Widget _unfold({required bool open, required VoidCallback onTap}) =>
    MaterialApp(
      home: Column(
        children: [
          Unfold(
            open: open,
            builder: (_) => open
                ? TextButton(onPressed: onTap, child: const Text("inside"))
                : const Text("never built while closing"),
          ),
        ],
      ),
    );

void main() {
  testWidgets("folds away what it last built open, untouchable, then nothing", (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(_unfold(open: false, onTap: () => taps++));
    expect(find.text("inside"), findsNothing);

    await tester.pumpWidget(_unfold(open: true, onTap: () => taps++));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.text("inside")).height, greaterThan(0));

    await tester.pumpWidget(_unfold(open: false, onTap: () => taps++));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text("inside"), findsOneWidget);
    await tester.tap(find.text("inside"), warnIfMissed: false);
    expect(taps, 0);

    await tester.pumpAndSettle();
    expect(find.text("inside"), findsNothing);
    expect(find.text("never built while closing"), findsNothing);
  });

  testWidgets("takes no time where the platform asks for no animation", (
    tester,
  ) async {
    Widget app(bool open) => MediaQuery(
      data: const MediaQueryData(disableAnimations: true),
      child: _unfold(open: open, onTap: () {}),
    );
    await tester.pumpWidget(app(true));
    await tester.pumpWidget(app(false));
    await tester.pump();
    expect(find.text("inside"), findsNothing);
  });
}
