import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_app/ui/chat/widgets/steer_strip.dart";

import "../fakes.dart";

void main() {
  final say = userMessage("use the other file");

  Future<void> pump(
    WidgetTester tester, {
    required ValueChanged<String> onWithdraw,
  }) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SteerStrip(
          steering: [say],
          onQueue: (_) {},
          onWithdraw: onWithdraw,
        ),
      ),
    ),
  );

  testWidgets("a say can be taken back", (tester) async {
    final withdrawn = <String>[];
    await pump(tester, onWithdraw: withdrawn.add);
    await tester.tap(find.byTooltip("Take back"));
    expect(withdrawn, [say.id]);
  });
}
