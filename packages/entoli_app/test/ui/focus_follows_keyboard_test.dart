import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_app/ui/focus_follows_keyboard.dart";

import "../harness.dart";

void main() {
  late TestApp app;

  setUp(() => app = TestApp.create());
  tearDown(() => app.dispose());

  final field = find.byType(TextField);
  final reply = find.byType(SelectableText);

  /// The chat page in the two parts that matter here.
  Future<void> pump(WidgetTester tester) => app.pump(
    tester,
    Scaffold(
      body: Column(children: const [SelectableText("a reply"), TextField()]),
    ),
  );

  testWidgets("the caret goes when the keyboard does", (tester) async {
    await pump(tester);
    await tester.tap(field);
    await softKeyboard(tester, up: true);
    expect(holdsCaret(tester, field), isTrue);

    await softKeyboard(tester, up: false);

    expect(holdsCaret(tester, field), isFalse);
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets("a page under a Scaffold is told when the keyboard is up", (
    tester,
  ) async {
    await app.pump(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => Text("keyboard ${KeyboardUp.of(context)}"),
        ),
      ),
    );
    expect(find.text("keyboard false"), findsOneWidget);

    await softKeyboard(tester, up: true);
    expect(find.text("keyboard true"), findsOneWidget);

    await softKeyboard(tester, up: false);
    expect(find.text("keyboard false"), findsOneWidget);
  });

  testWidgets("a field the keyboard was never up for is left alone", (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(field);
    await tester.pumpAndSettle();
    expect(holdsCaret(tester, field), isTrue);

    // Insets that were never raised: nothing was taken away, so there is nothing
    // to answer for.
    await softKeyboard(tester, up: false);

    expect(holdsCaret(tester, field), isTrue);
  });

  testWidgets("a selection made while the keyboard was up keeps it", (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(field);
    await softKeyboard(tester, up: true);

    // Selecting text in a reply takes the focus and so closes the keyboard.
    await tester.tap(reply);
    await tester.pumpAndSettle();
    await softKeyboard(tester, up: false);

    expect(holdsCaret(tester, reply), isTrue);
    expect(holdsCaret(tester, field), isFalse);
  });
}
