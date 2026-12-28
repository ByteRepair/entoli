import "package:entoli_core/model/app_settings.dart";
import "package:entoli_tutorial/entoli_tutorial.dart"
    show TutorialAnchors, TutorialGuide, TutorialStep, TutorialStepMode;
import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";

import "package:entoli_app/app/composer.dart" show ComposerAction;
import "package:entoli_app/providers.dart" show appSettingsProvider;
import "package:entoli_app/ui/anchor_ids.dart"
    show
        composerFieldAnchor,
        composerItemAnchor,
        composerMenuAnchor,
        composerSendAnchor;
import "package:entoli_app/ui/app_shell.dart";
import "package:entoli_app/ui/selection.dart";
import "package:entoli_app/ui/tutorial.dart" show tutorialStepsProvider;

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

  Future<void> next(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(FilledButton, "Next"));
    await settleIo(tester);
  }

  /// One entry of the composer's `+` menu, told apart from a guide title of
  /// the same word.
  Finder menuItem(String label) => find.descendant(
    of: find.byWidgetPredicate((widget) => widget is PopupMenuItem),
    matching: find.text(label),
  );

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

      await next(tester);
      expect(find.text("Talking to the Model"), findsOneWidget);
      expect(nextEnabled(tester), isFalse);

      await sendMessage(tester, "Hello, I'm testing this");
      expect(nextEnabled(tester), isTrue);

      await next(tester);
      expect(find.text("The Chat"), findsOneWidget);
      expect(
        find.textContaining("The response is shown in the chat."),
        findsOneWidget,
      );
    },
  );

  testWidgets("the tutorial walks all ten steps to finished", (tester) async {
    useWindow(tester, const Size(1200, 800));
    await pumpAt(tester, finished: false);
    await io(tester, () => app.openSomeChat());
    await settleIo(tester);

    // 1 → 2: welcome to talking, and the message unlocks Next.
    await next(tester);
    expect(find.text("Talking to the Model"), findsOneWidget);
    expect(nextEnabled(tester), isFalse);
    await sendMessage(tester, "Hello, I'm testing this");
    expect(nextEnabled(tester), isTrue);

    // 2 → 3: the chat is highlighted.
    await next(tester);
    expect(find.text("The Chat"), findsOneWidget);
    expect(nextEnabled(tester), isTrue);

    // 3 → 4: the `+` button is clicked and its menu highlighted, blocked.
    await next(tester);
    expect(find.text("Composer Menu"), findsOneWidget);
    expect(
      find.text("The composer menu allows you to do various things."),
      findsOneWidget,
    );
    expect(menuItem("Image"), findsOneWidget);
    expect(menuItem("Agents"), findsOneWidget);
    expect(nextEnabled(tester), isTrue);
    // Highlighted and blocked: an entry does nothing when tapped.
    await tester.tapAt(tester.getCenter(menuItem("New Goal")));
    await settleIo(tester);
    expect(menuItem("Image"), findsOneWidget);
    expect(find.text("Composer Menu"), findsOneWidget);

    // The highlight is the whole menu, and an entry's is its whole row.
    final entries = find.byWidgetPredicate((widget) => widget is PopupMenuItem);
    final menu = [
      for (var i = 0; i < entries.evaluate().length; i++)
        tester.getRect(entries.at(i)),
    ].reduce((whole, rect) => whole.expandToInclude(rect));
    expect(TutorialAnchors.boxOf(composerMenuAnchor)?.rect, menu);
    final goal = TutorialAnchors.boxOf(
      composerItemAnchor(ComposerAction.newGoal),
    )!;
    expect(goal.rect.width, menu.width);
    expect(goal.rect.height, 48);

    // 4 → 5: the image and file entries.
    await next(tester);
    expect(find.text("Attachments"), findsOneWidget);
    expect(nextEnabled(tester), isTrue);

    // 5 → 6: the goal entry.
    await next(tester);
    expect(find.text("Goal mode"), findsOneWidget);
    expect(nextEnabled(tester), isTrue);

    // 6 → 7: the agents entry is live, and clicking it opens the agents menu.
    await next(tester);
    expect(find.text("Click the agent option."), findsOneWidget);
    expect(nextEnabled(tester), isFalse);
    await tester.tap(menuItem("Agents"));
    await settleIo(tester);
    expect(nextEnabled(tester), isTrue);

    // 7 → 8: the agents menu is highlighted, blocked.
    await next(tester);
    expect(
      find.textContaining("The agents menu allows you to call"),
      findsOneWidget,
    );
    expect(nextEnabled(tester), isTrue);
    // Highlighted and blocked: picking an agent does nothing.
    expect(find.text("@build"), findsOneWidget);
    await tester.tapAt(tester.getCenter(find.text("@build")));
    await settleIo(tester);
    expect(find.text("@build"), findsOneWidget);
    expect(
      find.textContaining("The agents menu allows you to call"),
      findsOneWidget,
    );

    // 8 → 9: the composer is emptied and the `+` menu opened again.
    await next(tester);
    expect(find.text("Click the skills option."), findsOneWidget);
    expect(menuItem("Skills"), findsOneWidget);
    expect(nextEnabled(tester), isFalse);
    await tester.tap(menuItem("Skills"));
    await settleIo(tester);
    expect(nextEnabled(tester), isTrue);

    // 9 → 10: the skills menu is highlighted, blocked.
    await next(tester);
    expect(find.textContaining("The agents can use skills"), findsOneWidget);
    // Highlighted and blocked: picking a skill does nothing.
    expect(find.text("/review"), findsOneWidget);
    await tester.tapAt(tester.getCenter(find.text("/review")));
    await settleIo(tester);
    expect(find.text("/review"), findsOneWidget);

    // 10 → done.
    await next(tester);
    expect(find.byType(TutorialGuide), findsNothing);
    expect(settings().tutorialFinished, isTrue);
    // The trigger the last step picked is not left in the composer.
    expect(
      tester.widget<TextField>(find.byType(TextField).last).controller?.text,
      isEmpty,
    );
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
              anchors: const [composerFieldAnchor, composerSendAnchor],
              mode: TutorialStepMode.interactive,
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
