import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/builtin_project.dart"
    show AnonymousProject, omadaBaseProject;
import "package:entoli_core/view/widgets/paper.dart" show Paper;
import "package:entoli_tutorial/entoli_tutorial.dart"
    show Anchors, TutorialGuide, TutorialStep, TutorialStepMode;
import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";

import "package:entoli_app/app/composer.dart" show ComposerAction;
import "package:entoli_app/providers.dart" show appSettingsProvider;
import "package:entoli_app/ui/anchor_ids.dart"
    show
        chatTitleAnchor,
        chatWorkspaceAnchor,
        composerFieldAnchor,
        composerItemAnchor,
        composerMenuAnchor,
        composerSendAnchor,
        deleteProjectAnchor,
        dialogConfirmAnchor,
        newProjectAnchor,
        newProjectCreateAnchor,
        newProjectDescriptionAnchor,
        newProjectNameAnchor,
        newProjectOmadaAnchor,
        projectMemoriesAnchor,
        projectRowAnchor,
        projectSettingsButtonAnchor,
        projectSettingsPanelAnchor,
        projectSwitcherAnchor,
        projectWorkspaceAnchor,
        projectsAreaAnchor,
        settingsCategoryAnchor;
import "package:entoli_app/ui/app_shell.dart";
import "package:entoli_app/ui/chat/chat_settings_page.dart"
    show ChatSettingsPage;
import "package:entoli_app/ui/selection.dart";
import "package:entoli_app/ui/settings/profile_card.dart";
import "package:entoli_app/ui/settings/settings_category.dart";
import "package:entoli_app/ui/settings/settings_page.dart";
import "package:entoli_app/ui/sidebar/project_palette.dart";
import "package:entoli_app/ui/sidebar/project_settings_page.dart"
    show ProjectSettingsPage;
import "package:entoli_app/ui/tutorial.dart" show tutorialStepsProvider;

import "../harness.dart";

void main() {
  late TestApp app;

  setUp(() => app = TestApp.create());
  tearDown(() => app.dispose());

  AppSettings settings() => app.container.read(appSettingsProvider);

  bool nextEnabled(WidgetTester tester) =>
      enabled(tester, find.widgetWithText(FilledButton, "Next"));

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

  /// The guide's window, found through the title it is showing.
  Finder guideWindow(String title) =>
      find.ancestor(of: find.text(title), matching: find.byType(Paper));

  test("the tutorial starts unfinished", () {
    expect(AppSettings().tutorialFinished, isFalse);
  });

  testWidgets(
    "an unfinished tutorial opens on launch and a message moves it on",
    (tester) async {
      await pumpAt(tester, finished: false);
      expect(find.byType(TutorialGuide), findsOneWidget);
      expect(find.text("Welcome to Entoli"), findsWidgets);
      expect(find.textContaining("The great connector."), findsOneWidget);
      expect(find.textContaining("tutorial of 10 steps"), findsOneWidget);
      expect(find.text("Step 1 of 10"), findsOneWidget);

      await io(tester, () => app.openSomeChat());
      await settleIo(tester);

      await next(tester);
      expect(find.text("Talking to the Model"), findsOneWidget);
      expect(find.text("Step 2 of 10"), findsOneWidget);
      expect(nextEnabled(tester), isFalse);

      await sendMessage(tester, "Hello, I'm testing this");
      expect(find.text("The Chat"), findsOneWidget);
      // Same chapter: the count moves per chapter, not per step.
      expect(find.text("Step 2 of 10"), findsOneWidget);
      expect(
        find.textContaining("The response is shown in the chat."),
        findsOneWidget,
      );
    },
  );

  testWidgets("the send hole follows the composer as it grows", (tester) async {
    useWindow(tester, const Size(1200, 800));
    await pumpAt(tester, finished: false);
    await io(tester, () => app.openSomeChat());
    await settleIo(tester);
    await next(tester);
    expect(find.text("Talking to the Model"), findsOneWidget);

    // Enough lines to grow the composer, which rises from the bottom and takes
    // the Send button with it.
    await tester.enterText(
      find.byType(TextField).last,
      "Hello,\nI am testing\nthis tutorial\nwith a few lines",
    );
    await tester.pumpAndSettle();

    await tester.tapAt(tester.getCenter(find.byIcon(Icons.send)));
    await settleIo(tester);
    expect(find.text("The Chat"), findsOneWidget);
  });

  testWidgets("the tutorial walks every step to finished", (tester) async {
    useWindow(tester, const Size(1200, 800));
    await pumpAt(tester, finished: false);
    // The welcome chat the tour leaves behind, which Finish returns to.
    final welcome = await io(
      tester,
      () => app.seedChat(title: "Welcome to Entoli"),
    );
    await io(tester, () => app.openSomeChat());
    await settleIo(tester);

    // 1 → 2: welcome to talking, and sending moves it on to the chat.
    await next(tester);
    expect(find.text("Talking to the Model"), findsOneWidget);
    expect(nextEnabled(tester), isFalse);
    await sendMessage(tester, "Hello, I'm testing this");

    // 2 → 3: the chat is highlighted.
    expect(find.text("The Chat"), findsOneWidget);
    expect(nextEnabled(tester), isTrue);
    // Walking back to it keeps Next open: the message is already sent.
    await tester.tap(find.widgetWithText(TextButton, "Previous"));
    await settleIo(tester);
    expect(find.text("Talking to the Model"), findsOneWidget);
    expect(nextEnabled(tester), isTrue);
    await next(tester);
    expect(find.text("The Chat"), findsOneWidget);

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
    expect(Anchors.boxOf(composerMenuAnchor)?.rect, menu);
    final goal = Anchors.boxOf(composerItemAnchor(ComposerAction.newGoal))!;
    expect(goal.rect.width, menu.width);
    expect(goal.rect.height, 48);

    // Walking back to the chat closes the menu the step opened, and forward
    // opens it again.
    await tester.tap(find.widgetWithText(TextButton, "Previous"));
    await settleIo(tester);
    expect(find.text("The Chat"), findsOneWidget);
    expect(menuItem("Agents"), findsNothing);
    await next(tester);
    expect(find.text("Composer Menu"), findsOneWidget);
    expect(menuItem("Agents"), findsOneWidget);

    // 4 → 5: the image and file entries.
    await next(tester);
    expect(find.text("Attachments"), findsOneWidget);
    expect(nextEnabled(tester), isTrue);

    // 5 → 6: the goal entry.
    await next(tester);
    expect(find.text("Goal mode"), findsOneWidget);
    expect(nextEnabled(tester), isTrue);

    // 6 → 7: the agents entry is live, and clicking it opens the agents menu,
    // which the guide turns to on its own.
    await next(tester);
    expect(find.text("Click the agent option."), findsOneWidget);
    expect(nextEnabled(tester), isFalse);
    // Only the entry the step names is live: the skills entry does nothing.
    await tester.tapAt(tester.getCenter(menuItem("Skills")));
    await settleIo(tester);
    expect(find.text("Click the agent option."), findsOneWidget);
    expect(menuItem("Skills"), findsOneWidget);
    await tester.tap(menuItem("Agents"));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(
      find.textContaining("The agents menu allows you to call"),
      findsOneWidget,
    );

    // Walking back to a step that points into the `+` menu opens one again,
    // though the menu the pick closed is still on its way out and its entries
    // still on screen.
    await tester.tap(find.widgetWithText(TextButton, "Previous"));
    await settleIo(tester);
    expect(find.text("Click the agent option."), findsOneWidget);
    final entry = Anchors.contextOf(
      composerItemAnchor(ComposerAction.attachImage),
    );
    expect(entry, isNotNull);
    expect(ModalRoute.of(entry!)?.isCurrent, isTrue);
    // The walk back emptied the composer, so the agents menu the pick opened
    // went with the `@` it left behind.
    expect(find.text("@build"), findsNothing);
    await tester.tap(menuItem("Agents"));
    await settleIo(tester);

    // 7 → 8: the agents menu is highlighted, blocked.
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
    // Only the skills entry is live: the agents entry does nothing.
    await tester.tapAt(tester.getCenter(menuItem("Agents")));
    await settleIo(tester);
    expect(find.text("Click the skills option."), findsOneWidget);
    expect(menuItem("Agents"), findsOneWidget);
    await tester.tap(menuItem("Skills"));
    await settleIo(tester);

    // 9 → 10: the skills menu is highlighted, blocked.
    expect(find.textContaining("The agents can use skills"), findsOneWidget);
    // Highlighted and blocked: picking a skill does nothing.
    expect(find.text("/review"), findsOneWidget);
    await tester.tapAt(tester.getCenter(find.text("/review")));
    await settleIo(tester);
    expect(find.text("/review"), findsOneWidget);

    // 10 → 11: Settings is opened over the chat, the page shut. The step
    // points at nothing, so the guide sits centred and stays there while
    // Settings slides in.
    await tester.tap(find.widgetWithText(FilledButton, "Next"));
    await tester.pump();
    for (var frame = 0; frame < 14; frame++) {
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text("The Settings Page"), findsOneWidget);
      final at = tester.getCenter(guideWindow("The Settings Page"));
      expect(at.dx, closeTo(600, 0.01));
      expect(at.dy, closeTo(400, 0.01));
    }
    await settleIo(tester);
    expect(find.byType(SettingsPage), findsOneWidget);
    expect(find.text("The Settings Page"), findsOneWidget);
    expect(
      find.textContaining(
        "The settings page allows you to customize many aspects of Entoli.",
      ),
      findsOneWidget,
    );
    // The trigger the skills step picked is cleared with the menu it opened.
    expect(find.text("/review"), findsNothing);

    // 11 → 12: the profile card, highlighted and blocked.
    await next(tester);
    expect(find.text("Profile Page"), findsOneWidget);
    expect(
      Anchors.boxOf(settingsCategoryAnchor(SettingsCategory.profile))?.rect,
      tester.getRect(
        find.descendant(
          of: find.byType(ProfileCard),
          matching: find.byType(InkWell),
        ),
      ),
    );
    await tester.tapAt(tester.getCenter(find.byType(ProfileCard)));
    await settleIo(tester);
    expect(find.text("Profile Page"), findsOneWidget);
    expect(find.text("Appearance"), findsOneWidget);

    // Walking back out of Settings returns to the chat, and forward opens it
    // again.
    await tester.tap(find.widgetWithText(TextButton, "Previous"));
    await settleIo(tester);
    expect(find.text("The Settings Page"), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, "Previous"));
    await settleIo(tester);
    expect(find.text("Skills menu"), findsOneWidget);
    expect(find.byType(SettingsPage), findsNothing);
    await next(tester);
    expect(find.byType(SettingsPage), findsOneWidget);
    await next(tester);
    expect(find.text("Profile Page"), findsOneWidget);

    // 12 → 13: agents and skills, both highlighted.
    await next(tester);
    expect(find.text("Agents and Skills"), findsOneWidget);
    final window =
        tester.view.physicalSize.height / tester.view.devicePixelRatio;
    for (final category in [SettingsCategory.agents, SettingsCategory.skills]) {
      final box = Anchors.boxOf(settingsCategoryAnchor(category));
      expect(box, isNotNull, reason: "$category");
      expect(box!.rect.bottom, lessThanOrEqualTo(window));
    }

    // 13 → 14: the sync row, which sits below the fold, is scrolled to.
    await next(tester);
    expect(find.text("Sync Menu"), findsOneWidget);
    expect(
      find.textContaining("Pair Entoli with your other devices"),
      findsOneWidget,
    );
    final sync = Anchors.boxOf(settingsCategoryAnchor(SettingsCategory.sync))!;
    expect(sync.rect.top, greaterThanOrEqualTo(0));
    expect(sync.rect.bottom, lessThanOrEqualTo(window));
    await tester.tapAt(sync.rect.center);
    await settleIo(tester);
    expect(find.text("Sync Menu"), findsOneWidget);
    expect(find.text("Appearance"), findsOneWidget);

    // 14 → 15: integrations and MCP servers.
    await next(tester);
    expect(find.text("Integrations and MCP Servers"), findsOneWidget);
    final mcp = Anchors.boxOf(settingsCategoryAnchor(SettingsCategory.mcp));
    expect(mcp, isNotNull);
    expect(mcp!.rect.bottom, lessThanOrEqualTo(window));

    // 15 → 16: image generation and voice.
    await next(tester);
    expect(find.text("Image Generation and Voice"), findsOneWidget);
    for (final category in [SettingsCategory.images, SettingsCategory.voice]) {
      final box = Anchors.boxOf(settingsCategoryAnchor(category));
      expect(box, isNotNull, reason: "$category");
      expect(box!.rect.bottom, lessThanOrEqualTo(window));
    }

    // 16 → 17: Settings is backed out of, and the project switcher in the
    // sidebar is live: clicking it opens the project palette, which the guide
    // turns to on its own.
    await next(tester);
    expect(find.byType(SettingsPage), findsNothing);
    expect(find.text("The Project Switcher"), findsOneWidget);
    expect(nextEnabled(tester), isFalse);
    final switcher = Anchors.boxOf(projectSwitcherAnchor);
    expect(switcher, isNotNull);
    await tester.tapAt(switcher!.rect.center);
    await settleIo(tester);

    // 17 → 18: the projects area is highlighted, blocked.
    expect(find.byType(ProjectPalette), findsOneWidget);
    expect(find.text("Your Projects"), findsOneWidget);
    expect(
      find.textContaining("local and synced from other devices"),
      findsOneWidget,
    );
    expect(Anchors.boxOf(projectsAreaAnchor), isNotNull);
    expect(nextEnabled(tester), isTrue);

    Finder row(String label) => find.descendant(
      of: find.byType(ProjectPalette),
      matching: find.text(label),
    );
    final selected = app.container.read(selectedProjectProvider);

    // Walking back to the switcher closes the palette it opened, so the
    // switcher is in reach again; back once more reopens Settings.
    await tester.tap(find.widgetWithText(TextButton, "Previous"));
    await settleIo(tester);
    expect(find.text("The Project Switcher"), findsOneWidget);
    expect(find.byType(ProjectPalette), findsNothing);
    expect(nextEnabled(tester), isFalse);
    await tester.tap(find.widgetWithText(TextButton, "Previous"));
    await settleIo(tester);
    expect(find.text("Image Generation and Voice"), findsOneWidget);
    expect(find.byType(SettingsPage), findsOneWidget);
    await next(tester);
    expect(find.byType(SettingsPage), findsNothing);
    await tester.tapAt(Anchors.boxOf(projectSwitcherAnchor)!.rect.center);
    await settleIo(tester);
    expect(find.text("Your Projects"), findsOneWidget);

    // 18 → 19: the Anon row, highlighted and blocked.
    await next(tester);
    expect(
      find.textContaining("temporary chats that get deleted"),
      findsOneWidget,
    );
    expect(Anchors.boxOf(projectRowAnchor(AnonymousProject().dir)), isNotNull);
    await tester.tapAt(tester.getCenter(row("Anon")));
    await settleIo(tester);
    expect(find.byType(ProjectPalette), findsOneWidget);
    expect(app.container.read(selectedProjectProvider), selected);

    // 19 → 20: the My Team row, highlighted and blocked.
    await next(tester);
    expect(
      find.textContaining("group chat of all your agents"),
      findsOneWidget,
    );
    expect(Anchors.boxOf(projectRowAnchor(omadaBaseProject)), isNotNull);
    await tester.tapAt(tester.getCenter(row("My Team")));
    await settleIo(tester);
    expect(find.byType(ProjectPalette), findsOneWidget);
    expect(app.container.read(selectedProjectProvider), selected);

    // 20 → 21: the New Project button is live, and the new project page it
    // opens is where the guide turns to on its own.
    await next(tester);
    expect(find.text("A New Project"), findsOneWidget);
    expect(find.text("Let's create a new project."), findsOneWidget);
    expect(Anchors.boxOf(newProjectAnchor), isNotNull);
    expect(nextEnabled(tester), isFalse);
    await tester.tapAt(
      tester.getCenter(
        find.descendant(
          of: find.byType(ProjectPalette),
          matching: find.text("New Project"),
        ),
      ),
    );
    await settleIo(tester);

    // 21 → 22: the two fields are live, and Next waits on a name the project
    // can be made with — the step suggests one without asking for it.
    expect(find.text("Project Details"), findsOneWidget);
    expect(find.text("New project"), findsOneWidget);
    expect(
      find.textContaining("You can name the project something like"),
      findsOneWidget,
    );
    expect(Anchors.boxOf(newProjectNameAnchor), isNotNull);
    expect(Anchors.boxOf(newProjectDescriptionAnchor), isNotNull);
    expect(nextEnabled(tester), isFalse);
    // Back to the button: its page closes, and clicking it opens a fresh one.
    await tester.tap(find.widgetWithText(TextButton, "Previous"));
    await settleIo(tester);
    expect(find.text("A New Project"), findsOneWidget);
    expect(find.text("New project"), findsNothing);
    expect(nextEnabled(tester), isFalse);
    await tester.tapAt(
      tester.getCenter(
        find.descendant(
          of: find.byType(ProjectPalette),
          matching: find.text("New Project"),
        ),
      ),
    );
    await settleIo(tester);
    expect(find.text("Project Details"), findsOneWidget);
    expect(nextEnabled(tester), isFalse);
    // Any name will do, and the description is only a suggestion.
    await tester.enterText(find.widgetWithText(TextField, "Name"), "Holiday");
    await tester.pump();
    expect(nextEnabled(tester), isTrue);

    // 22 → 23: the Omada switch is highlighted and blocked, the Create button
    // is live, and making the project opens the plan chat in it.
    await next(tester);
    expect(find.text("Omada Toggle"), findsOneWidget);
    expect(nextEnabled(tester), isFalse);
    expect(Anchors.boxOf(newProjectOmadaAnchor), isNotNull);
    expect(Anchors.boxOf(newProjectCreateAnchor), isNotNull);
    final omada = find.widgetWithText(SwitchListTile, "Team chats (Omada)");
    expect(tester.widget<SwitchListTile>(omada).value, isFalse);
    await tester.tapAt(tester.getCenter(omada));
    await settleIo(tester);
    expect(tester.widget<SwitchListTile>(omada).value, isFalse);
    expect(find.text("Omada Toggle"), findsOneWidget);

    await tester.tapAt(tester.getCenter(find.text("Create")));
    await settleIo(tester, least: 20);

    // 23 → 24: the project is made, a chat asking for a plan is opened in it,
    // and the guide turns to that chat's title bar on its own.
    expect(app.container.read(selectedProjectProvider).project, "Holiday");
    expect(find.byType(ProjectPalette), findsNothing);
    expect(
      find.textContaining("Access the chat settings by clicking"),
      findsOneWidget,
    );
    expect(nextEnabled(tester), isFalse);
    expect(app.container.read(selectedChatIdProvider), isNotNull);
    expect(find.text("Plan"), findsWidgets);
    expect(find.textContaining("Let's plan this"), findsOneWidget);
    expect(find.textContaining("I've created a my-plan.md"), findsOneWidget);
    expect(Anchors.boxOf(chatTitleAnchor), isNotNull);
    await tester.tapAt(Anchors.boxOf(chatTitleAnchor)!.rect.center);
    await settleIo(tester);

    // 24 → 25: the chat settings are open, and the chat workspace row is lit
    // and blocked.
    expect(find.byType(ChatSettingsPage), findsOneWidget);
    expect(
      find.textContaining("You can edit any chat settings"),
      findsOneWidget,
    );
    expect(Anchors.boxOf(chatWorkspaceAnchor), isNotNull);
    expect(nextEnabled(tester), isTrue);
    // Walking back to the title closes them, and the title opens them again.
    await tester.tap(find.widgetWithText(TextButton, "Previous"));
    await settleIo(tester);
    expect(find.byType(ChatSettingsPage), findsNothing);
    expect(find.textContaining("Access the chat settings"), findsOneWidget);
    await tester.tapAt(Anchors.boxOf(chatTitleAnchor)!.rect.center);
    await settleIo(tester);
    expect(find.byType(ChatSettingsPage), findsOneWidget);

    // 25 → 26: the chat settings close, and the sidebar's project workspace
    // button is lit and blocked.
    await next(tester);
    expect(find.byType(ChatSettingsPage), findsNothing);
    expect(
      find.textContaining("You can access the project workspace"),
      findsOneWidget,
    );
    expect(Anchors.boxOf(projectWorkspaceAnchor), isNotNull);
    expect(nextEnabled(tester), isTrue);

    // 26 → 27: the memories button is lit and blocked.
    await next(tester);
    expect(find.textContaining("Long-term memories"), findsOneWidget);
    expect(Anchors.boxOf(projectMemoriesAnchor), isNotNull);
    await tester.tapAt(Anchors.boxOf(projectMemoriesAnchor)!.rect.center);
    await settleIo(tester);
    expect(find.textContaining("Long-term memories"), findsOneWidget);

    // 27 → 28: the project settings button is live, and clicking it opens the
    // project settings panel, which the guide turns to on its own.
    await next(tester);
    expect(
      find.textContaining("You can access the project settings"),
      findsOneWidget,
    );
    expect(Anchors.boxOf(projectSettingsButtonAnchor), isNotNull);
    expect(nextEnabled(tester), isFalse);
    await tester.tapAt(Anchors.boxOf(projectSettingsButtonAnchor)!.rect.center);
    await settleIo(tester);

    // 28 → 29: the panel is lit and blocked.
    expect(find.byType(ProjectSettingsPage), findsOneWidget);
    expect(
      find.textContaining("This is the project settings panel"),
      findsOneWidget,
    );
    expect(Anchors.boxOf(projectSettingsPanelAnchor), isNotNull);
    expect(nextEnabled(tester), isTrue);
    // Back to the button closes the panel, and clicking it opens it again.
    await tester.tap(find.widgetWithText(TextButton, "Previous"));
    await settleIo(tester);
    expect(find.byType(ProjectSettingsPage), findsNothing);
    await tester.tapAt(Anchors.boxOf(projectSettingsButtonAnchor)!.rect.center);
    await settleIo(tester);
    expect(find.byType(ProjectSettingsPage), findsOneWidget);

    // 29 → 30: Delete Project is live; clicking it asks, and the dialog's own
    // confirm is live so the project can be deleted.
    await next(tester);
    expect(find.text("Deleting a Project"), findsOneWidget);
    expect(
      find.textContaining("Click the Delete Project button"),
      findsOneWidget,
    );
    expect(Anchors.boxOf(deleteProjectAnchor), isNotNull);
    expect(nextEnabled(tester), isFalse);
    await tester.tapAt(Anchors.boxOf(deleteProjectAnchor)!.rect.center);
    await settleIo(tester);
    expect(find.text("Delete project?"), findsOneWidget);
    final confirm = Anchors.boxOf(dialogConfirmAnchor);
    expect(confirm, isNotNull);
    await tester.tapAt(confirm!.rect.center);
    await settleIo(tester, least: 20);

    // 30 → 31: the project is gone and the app is back on the new chat, with
    // everything blocked.
    expect(app.container.read(selectedProjectProvider).project, isNull);
    expect(app.container.read(selectedChatIdProvider), isNull);
    expect(find.byType(ProjectSettingsPage), findsNothing);
    expect(
      find.textContaining("Thank you for taking the time"),
      findsOneWidget,
    );
    expect(find.text("Step 10 of 10"), findsOneWidget);
    expect(
      enabled(tester, find.widgetWithText(FilledButton, "Finish")),
      isTrue,
    );
    await tester.tap(find.widgetWithText(FilledButton, "Finish"));
    await settleIo(tester);
    expect(find.byType(TutorialGuide), findsNothing);
    expect(find.byType(SettingsPage), findsNothing);
    expect(settings().tutorialFinished, isTrue);
    // Finish leaves the user on the welcome chat the tour made.
    expect(app.container.read(selectedProjectProvider).project, isNull);
    expect(app.container.read(selectedChatIdProvider), welcome.state.id);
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
      expect(holdsCaret(tester, composer()), isFalse);

      await tester.tapAt(tester.getCenter(composer()));
      await settleIo(tester);
      expect(holdsCaret(tester, composer()), isTrue);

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

      // The step is the only one, so its forward button ends the tutorial.
      await tester.tap(find.widgetWithText(FilledButton, "Finish"));
      await settleIo(tester);
      expect(find.byType(TutorialGuide), findsNothing);

      await tester.tapAt(tester.getCenter(find.byTooltip("New chat")));
      await settleIo(tester);
      expect(app.container.read(selectedChatIdProvider), isNull);
    });
  });
}
