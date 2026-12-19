import "package:entoli_app/ui/cephalon/launch_dialog.dart";
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";

import "../harness.dart";

const _question =
    "Do you want to launch Cephalon mode? This will allow the agent full "
    "control of your device to automate tasks.";
const _warning = "Only use it with a trusted provider.";

void main() {
  late TestApp app;

  setUp(() => app = TestApp.create());
  tearDown(() => app.dispose());

  /// The launch question, open, and what it will answer.
  Future<Future<bool> Function()> ask(WidgetTester tester) async {
    late BuildContext context;
    await app.pump(
      tester,
      Scaffold(
        body: Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      ),
    );
    final answer = confirmLaunch(context);
    await tester.pumpAndSettle();
    return () => answer;
  }

  testWidgets("asks before launching, the last sentence in red", (
    tester,
  ) async {
    await ask(tester);

    expect(find.text("Launch Cephalon?"), findsOneWidget);
    final rich = tester.widget<RichText>(
      find.byWidgetPredicate(
        (w) => w is RichText && w.text.toPlainText().contains(_warning),
      ),
    );
    expect(rich.text.toPlainText(), contains(_question));
    TextSpan? warning;
    rich.text.visitChildren((span) {
      if (span is TextSpan && span.text == _warning) warning = span;
      return true;
    });
    final error = Theme.of(
      tester.element(find.byType(AlertDialog)),
    ).colorScheme.error;
    expect(warning?.style?.color, error);
  });

  testWidgets("Launch answers yes", (tester) async {
    final answer = await ask(tester);
    await tester.tap(find.widgetWithText(FilledButton, "Launch"));
    await tester.pumpAndSettle();

    expect(await answer(), isTrue);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets("Cancel answers no", (tester) async {
    final answer = await ask(tester);
    await tester.tap(find.text("Cancel"));
    await tester.pumpAndSettle();

    expect(await answer(), isFalse);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets("dismissed is no", (tester) async {
    final answer = await ask(tester);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();

    expect(await answer(), isFalse);
  });
}
