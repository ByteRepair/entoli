import "package:entoli_core/model/app_settings.dart";
import "package:entoli_tutorial/entoli_tutorial.dart" show TutorialGuide;
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";

import "package:entoli_app/providers.dart" show appSettingsProvider;
import "package:entoli_app/ui/app_shell.dart";

import "../harness.dart";

void main() {
  late TestApp app;

  setUp(() => app = TestApp.create());
  tearDown(() => app.dispose());

  AppSettings settings() => app.container.read(appSettingsProvider);

  Future<void> pumpAt(WidgetTester tester, {required bool finished}) async {
    await io(
      tester,
      () => app.seedSettings(
        AppSettings(licenceAccepted: true, tutorialFinished: finished),
      ),
    );
    await app.pump(tester, const AppShell());
    await tester.pump();
  }

  test("the tutorial starts unfinished", () {
    expect(AppSettings().tutorialFinished, isFalse);
  });

  testWidgets("an unfinished tutorial opens on launch and Next finishes it", (
    tester,
  ) async {
    await pumpAt(tester, finished: false);
    expect(find.byType(TutorialGuide), findsOneWidget);
    expect(find.text("Welcome to Entoli"), findsWidgets);
    expect(find.text("Let's take a quick tour of Entoli."), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, "Next"));
    await settleIo(tester);
    expect(find.byType(TutorialGuide), findsNothing);
    expect(settings().tutorialFinished, isTrue);
  });

  testWidgets("a finished tutorial stays away on launch", (tester) async {
    await pumpAt(tester, finished: true);
    expect(find.byType(TutorialGuide), findsNothing);
  });

  testWidgets("skipping the tutorial records that it was finished", (
    tester,
  ) async {
    await pumpAt(tester, finished: false);
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(
      find.text("Are you sure you want to skip the tutorial?"),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(FilledButton, "Skip"));
    await settleIo(tester);
    expect(find.byType(TutorialGuide), findsNothing);
    expect(settings().tutorialFinished, isTrue);
  });
}
