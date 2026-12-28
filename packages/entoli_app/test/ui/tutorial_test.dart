import "package:entoli_core/model/app_settings.dart";
import "package:entoli_tutorial/entoli_tutorial.dart"
    show TutorialGuide, TutorialStep;
import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";

import "package:entoli_app/providers.dart" show appSettingsProvider;
import "package:entoli_app/ui/app_shell.dart";
import "package:entoli_app/ui/selection.dart";
import "package:entoli_app/ui/tutorial.dart" show tutorialStepsProvider;
import "package:entoli_app/ui/tutorial_anchors.dart"
    show tutorialComposerFieldAnchor, tutorialComposerSendAnchor;

import "../harness.dart";

void main() {
  late TestApp app;

  setUp(() => app = TestApp.create());
  tearDown(() => app.dispose());

  AppSettings settings() => app.container.read(appSettingsProvider);

  bool nextEnabled(WidgetTester tester) =>
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, "Next"))
          .onPressed !=
      null;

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

  testWidgets(
    "an unfinished tutorial opens on launch and a message opens Next",
    (tester) async {
      await pumpAt(tester, finished: false);
      expect(find.byType(TutorialGuide), findsOneWidget);
      expect(find.text("Welcome to Entoli"), findsWidgets);
      expect(find.textContaining("The great connector."), findsOneWidget);

      await io(tester, () => app.openSomeChat());
      await settleIo(tester);

      await tester.tap(find.widgetWithText(FilledButton, "Next"));
      await settleIo(tester);
      expect(find.text("Talking to the Model"), findsOneWidget);
      expect(nextEnabled(tester), isFalse);

      await sendMessage(tester, "Hello, I'm testing this");
      expect(nextEnabled(tester), isTrue);

      await tester.tap(find.widgetWithText(FilledButton, "Next"));
      await settleIo(tester);
      expect(find.byType(TutorialGuide), findsNothing);
      expect(settings().tutorialFinished, isTrue);
    },
  );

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

  group("an interactive step", () {
    // The composer's own step: the field and Send stay live under the scrim,
    // the rest of the page does not.
    Future<void> pumpInteractive(WidgetTester tester) async {
      app.dispose();
      app = TestApp.create(
        overrides: [
          tutorialStepsProvider.overrideWithValue([
            TutorialStep(
              id: "composer",
              title: "Say something",
              anchors: const [
                tutorialComposerFieldAnchor,
                tutorialComposerSendAnchor,
              ],
              interactive: true,
              content: (_) => const Text("Type into the composer."),
            ),
          ]),
        ],
      );
      useWindow(tester, const Size(1200, 800));
      await io(
        tester,
        () => app.seedSettings(
          AppSettings(licenceAccepted: true, tutorialFinished: false),
        ),
      );
      await app.pump(tester, const AppShell());
      await settleIo(tester);
      await io(tester, () => app.openSomeChat());
      await settleIo(tester);
    }

    Finder composer() => find.byType(TextField).last;

    bool composerFocused(WidgetTester tester) => tester
        .widget<EditableText>(
          find
              .descendant(of: composer(), matching: find.byType(EditableText))
              .first,
        )
        .focusNode
        .hasFocus;

    Future<void> chord(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settleIo(tester);
    }

    testWidgets("the anchor takes taps and typing while the page is blocked", (
      tester,
    ) async {
      await pumpInteractive(tester);
      expect(find.byType(TutorialGuide), findsOneWidget);
      final chat = app.container.read(selectedChatIdProvider);

      await tester.tapAt(tester.getCenter(find.byTooltip("New chat")));
      await settleIo(tester);
      expect(app.container.read(selectedChatIdProvider), chat);
      expect(composerFocused(tester), isFalse);

      await tester.tapAt(tester.getCenter(composer()));
      await settleIo(tester);
      expect(composerFocused(tester), isTrue);

      tester.testTextInput.enterText("half a thought");
      await tester.pump();
      expect(find.text("half a thought"), findsOneWidget);
    });

    testWidgets("the app's shortcuts stay off", (tester) async {
      await pumpInteractive(tester);
      final chat = app.container.read(selectedChatIdProvider);

      await chord(tester, LogicalKeyboardKey.keyN);

      expect(app.container.read(selectedChatIdProvider), chat);
    });

    testWidgets("finishing the step hands the page back", (tester) async {
      await pumpInteractive(tester);

      await tester.tap(find.widgetWithText(FilledButton, "Next"));
      await settleIo(tester);
      expect(find.byType(TutorialGuide), findsNothing);

      await tester.tapAt(tester.getCenter(find.byTooltip("New chat")));
      await settleIo(tester);
      expect(app.container.read(selectedChatIdProvider), isNull);
    });
  });
}
