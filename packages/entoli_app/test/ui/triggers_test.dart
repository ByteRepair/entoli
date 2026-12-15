import "package:clock/clock.dart";
import "package:flutter/material.dart";
import "package:flutter_markdown_plus/flutter_markdown_plus.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/date_words.dart" show describeFire;
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/trigger.dart";
import "package:entoli_core/model/temp_chat_ttl.dart";
import "package:entoli_app/providers.dart";
import "package:entoli_app/ui/selection.dart";
import "package:entoli_app/ui/triggers/incoming_open.dart";
import "package:entoli_app/ui/settings/settings_page.dart";
import "package:entoli_app/ui/widgets/prompt_field.dart";
import "package:entoli_app/ui/widgets/resettable_field.dart"
    show LabelledField, defaultOptionLabel;
import "package:entoli_app/ui/settings/settings_category.dart";

import "../fakes.dart";
import "../harness.dart";

/// The clock every page here reads, so a row's "when" is worded against a
/// known today rather than the machine's.
final _now = DateTime(2026, 7, 1, 12);

/// Save on the editor's bar, which is over the list's own words.
Future<void> _save(WidgetTester tester) async {
  await tester.pump();
  await tester.tap(
    find.descendant(of: find.byType(AppBar), matching: find.text("Save")),
  );
  await settleIo(tester);
}

void main() {
  testWidgets("a platform with no clock does not list the category", (
    tester,
  ) async {
    final app = TestApp.create();
    addTearDown(app.dispose);
    useWindow(tester, const Size(400, 900));
    await app.pump(tester, const SettingsPage());

    expect(tile("Triggers"), findsNothing);
    expect(tile("General"), findsOneWidget);
  });

  testWidgets(
    "the description is the honest one per what the platform can do",
    (tester) async {
      // Linux's answer: notifications over the session bus, nothing to wake
      // the process with. The list works; the description is the honest one.
      final alarms = FakeReminderAlarms(schedulesOverride: false);
      var app = TestApp.create(reminderAlarms: alarms);
      addTearDown(app.dispose);
      useWindow(tester, const Size(400, 900));
      await pumpSettings(tester, app, SettingsCategory.triggers);

      expect(
        find.textContaining("caught up at the next launch"),
        findsOneWidget,
      );
      expect(find.textContaining("even when the app is closed"), findsNothing);
      expect(find.text("Add trigger"), findsOneWidget);

      // One that can fire closed says that instead.
      app.dispose();
      app = TestApp.create(reminderAlarms: FakeReminderAlarms());
      await pumpSettings(tester, app, SettingsCategory.triggers);

      expect(
        find.textContaining("even when the app is closed"),
        findsOneWidget,
      );
      expect(find.textContaining("caught up at the next launch"), findsNothing);
    },
  );

  testWidgets("lists reminders with their next fire", (tester) async {
    final alarms = FakeReminderAlarms();
    // Far enough past the fixed clock that the row's wording is the short
    // date, never today or tomorrow.
    final fires = DateTime(2027, 3, 5, 20, 30);
    final app = TestApp.create(
      clock: Clock.fixed(_now),
      reminderAlarms: alarms,
      triggers: [
        Trigger(
          id: "r1",
          name: "Morning sweep",
          prompt: "check builds",
          source: ScheduleSource(at: fires),
          nextFireAt: fires,
          requestCode: 1,
        ),
      ],
    );
    addTearDown(app.dispose);
    useWindow(tester, const Size(400, 900));
    await pumpSettings(tester, app, SettingsCategory.triggers);

    expect(find.text("Morning sweep"), findsOneWidget);
    expect(find.byType(Switch), findsOneWidget);
    expect(find.text("Add trigger"), findsOneWidget);
    // And the row says when it next fires — the wording the row derives.
    expect(
      find.textContaining(
        describeFire(fires, _now, AppLanguage.english.translations),
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    "a permission granted in the system settings shows on the way back",
    (tester) async {
      final alarms = FakeReminderAlarms()..exact = false;
      final app = TestApp.create(reminderAlarms: alarms);
      addTearDown(app.dispose);
      useWindow(tester, const Size(400, 900));
      await pumpSettings(tester, app, SettingsCategory.triggers);
      expect(find.text("Exact times are not granted"), findsOneWidget);

      // Granted while the app is behind the system settings, then the app is
      // brought back to the foreground: the page needs to re-read rather than
      // keep what it first asked.
      alarms.exact = true;
      app.container.read(appResumesProvider.notifier).resumed();
      await settleIo(tester);

      expect(find.text("Exact times are not granted"), findsNothing);
    },
  );

  testWidgets("saving an empty prompt is refused", (tester) async {
    final alarms = FakeReminderAlarms();
    final app = TestApp.create(reminderAlarms: alarms);
    addTearDown(app.dispose);
    useWindow(tester, const Size(400, 900));
    await pumpSettings(tester, app, SettingsCategory.triggers);

    await tester.tap(find.text("Add trigger"));
    await tester.pumpAndSettle();

    expect(find.textContaining("Write the prompt first."), findsOneWidget);
    expect(
      tester
          .widget<TextButton>(
            find.descendant(
              of: find.byType(AppBar),
              matching: find.widgetWithText(TextButton, "Save"),
            ),
          )
          .onPressed,
      isNull,
    );
  });

  testWidgets("a saved reminder is listed and on disk", (tester) async {
    final alarms = FakeReminderAlarms();
    final app = TestApp.create(reminderAlarms: alarms);
    addTearDown(app.dispose);
    useWindow(tester, const Size(400, 900));
    await pumpSettings(tester, app, SettingsCategory.triggers);

    await tester.tap(find.text("Add trigger"));
    await settleIo(tester);

    await writePrompt(tester, "Summarise the workspace");
    await _save(tester);

    // The editor closed and the row is there, named by its only text.
    await pumpUntil(tester, find.textContaining("Summarise the workspace"));
    expect(app.container.read(triggersProvider), hasLength(1));
    // The alarm request code was assigned.
    expect(
      app.container.read(triggersProvider).single.requestCode,
      greaterThanOrEqualTo(1),
    );
  });

  group("the editor", () {
    late TestApp app;

    /// The member dropdown, by its label — the project dropdown beside it is
    /// the same type.
    Finder memberDropdown() => find.descendant(
      of: find.widgetWithText(LabelledField, "Address to"),
      matching: find.byType(DropdownButtonFormField<String?>),
    );

    Future<void> openEditor(WidgetTester tester, {Trigger? trigger}) async {
      app = TestApp.create(
        clock: Clock.fixed(_now),
        reminderAlarms: FakeReminderAlarms(),
        triggers: [?trigger],
      );
      addTearDown(app.dispose);
      useWindow(tester, const Size(400, 900));
      await pumpSettings(tester, app, SettingsCategory.triggers);
      await tester.tap(
        find.text(trigger == null ? "Add trigger" : trigger.name),
      );
      await settleIo(tester);
    }

    Trigger seeded({String prompt = "check builds"}) => Trigger(
      id: "r1",
      name: "Morning sweep",
      prompt: prompt,
      source: ScheduleSource(at: _now.add(const Duration(hours: 3))),
      nextFireAt: _now.add(const Duration(hours: 3)),
      requestCode: 1,
    );

    testWidgets("the prompt is shown as the message it will send", (
      tester,
    ) async {
      await openEditor(tester, trigger: seeded(prompt: "# Sweep\n\n- builds"));

      expect(
        tester.widget<MarkdownBody>(find.byType(MarkdownBody)).data,
        "# Sweep\n\n- builds",
      );
    });

    testWidgets("with nothing written yet the preview says what goes there", (
      tester,
    ) async {
      await openEditor(tester);

      expect(find.byType(MarkdownBody), findsNothing);
      expect(find.text("What should the agent do?"), findsOneWidget);
    });

    testWidgets("what the prompt page saves comes back to the preview", (
      tester,
    ) async {
      await openEditor(tester);
      await writePrompt(tester, "Summarise **everything**");

      expect(find.byType(PromptEditor), findsNothing);
      expect(
        tester.widget<MarkdownBody>(find.byType(MarkdownBody)).data,
        "Summarise **everything**",
      );
    });

    testWidgets("leaving with an edit asks first, and leaving without one "
        "does not", (tester) async {
      await openEditor(tester, trigger: seeded());

      // Untouched: back leaves at once.
      await tester.pageBack();
      await settleIo(tester);
      expect(find.text("Edit trigger"), findsNothing);

      await tester.tap(find.text("Morning sweep"));
      await settleIo(tester);
      await tester.enterText(find.widgetWithText(TextField, "Name"), "Evening");
      await tester.pageBack();
      await settleIo(tester);
      expect(
        find.text("Throw away the edits to this trigger?"),
        findsOneWidget,
      );

      await tester.tap(find.text("Discard"));
      await settleIo(tester);
      expect(find.text("Edit trigger"), findsNothing);
      expect(app.container.read(triggersProvider).single.name, "Morning sweep");
    });

    testWidgets("discarding leaves the prompt as it was", (tester) async {
      await openEditor(tester, trigger: seeded());

      await tester.tap(promptPreview("Prompt"));
      await settleIo(tester);
      typeInPrompt(tester, "something else entirely");
      await tester.pump();
      await tester.pageBack();
      await settleIo(tester);
      await tester.tap(find.text("Discard"));
      await settleIo(tester);

      expect(find.byType(PromptEditor), findsNothing);
      expect(
        tester.widget<MarkdownBody>(find.byType(MarkdownBody)).data,
        "check builds",
      );
    });

    testWidgets(
      "the prompt page completes a command, the way the composer does",
      (tester) async {
        await openEditor(tester);
        await tester.tap(promptPreview("Prompt"));
        await settleIo(tester);

        typeInPrompt(tester, "/rev");
        await settleIo(tester);
        await tester.tap(find.text("/revert"));
        await settleIo(tester);

        expect(promptEditorText(tester).text, "/revert ");
      },
    );

    testWidgets("the + button opens the agent menu there too", (tester) async {
      await openEditor(tester);
      await tester.tap(promptPreview("Prompt"));
      await settleIo(tester);

      await tester.tap(find.byTooltip("Insert"));
      await settleIo(tester);
      await tester.tap(find.text("Agents"));
      await settleIo(tester);

      expect(find.text("@explore"), findsOneWidget);
    });

    testWidgets("temporary chat is the chat settings combobox, and is saved", (
      tester,
    ) async {
      await openEditor(tester);
      await writePrompt(tester, "check builds");
      await scrollTo(tester, find.text("Temporary chat"));

      final ttl = find.descendant(
        of: find.widgetWithText(LabelledField, "Temporary chat"),
        matching: find.byType(DropdownButtonFormField<TempChatTtl?>),
      );
      expect(ttl, findsOneWidget);
      expect(find.textContaining("$defaultOptionLabel ("), findsWidgets);

      await tester.tap(ttl);
      await settleIo(tester);
      await tester.tap(find.text("24 hours").last);
      await settleIo(tester);

      await _save(tester);

      expect(
        app.container.read(triggersProvider).single.tempChatTtl,
        TempChatTtl.hours24,
      );
    });

    testWidgets("a member is picked from the library and saved sigil-off", (
      tester,
    ) async {
      await openEditor(tester);
      await writePrompt(tester, "triage the bugs");

      await scrollTo(tester, find.text("Address to"));
      await tester.tap(memberDropdown());
      await settleIo(tester);
      await tester.tap(find.text("@explore").last);
      await settleIo(tester);

      await _save(tester);

      final stored = app.container.read(triggersProvider).single;
      expect(stored.member, "explore");
    });

    testWidgets("the row names who the fire is addressed to", (tester) async {
      await openEditor(tester, trigger: seeded().copyWith(member: "explore"));
      await settleIo(tester);

      await pumpUntil(tester, find.textContaining("@explore"));
    });

    testWidgets("files to watch are added one at a time, and saved", (
      tester,
    ) async {
      await openEditor(tester);
      await writePrompt(tester, "Summarise the log");
      await tester.tap(find.text("Files"));
      await tester.pump();
      expect(find.text("Name at least one path to watch."), findsOneWidget);

      for (final path in ["build.log", "project:notes.md"]) {
        await tester.enterText(
          find.widgetWithText(TextField, "Path to watch"),
          path,
        );
        await tester.tap(find.byTooltip("Add path"));
        await tester.pump();
      }
      expect(find.text("build.log"), findsOneWidget);
      await _save(tester);

      final source =
          app.container.read(triggersProvider).single.source as FileSource;
      expect(source.paths, ["build.log", "project:notes.md"]);
    });

    testWidgets("one the agent set has no Save, and is deleted from its bar", (
      tester,
    ) async {
      await openEditor(
        tester,
        trigger: Trigger(
          id: "r1",
          name: "Morning sweep",
          prompt: "check builds",
          source: ScheduleSource(at: _now.add(const Duration(hours: 3))),
          byAgent: true,
        ),
      );

      expect(find.textContaining("set by the agent"), findsOneWidget);
      expect(
        find.descendant(of: find.byType(AppBar), matching: find.text("Save")),
        findsNothing,
      );
      await tester.tap(find.byTooltip("Delete trigger"));
      await settleIo(tester);
      await tester.tap(find.text("Delete").last);
      await settleIo(tester);

      expect(app.container.read(triggersProvider), isEmpty);
      expect(find.text("Edit trigger"), findsNothing);
    });

    testWidgets("a member the library has lost keeps its name and says so", (
      tester,
    ) async {
      await openEditor(tester, trigger: seeded().copyWith(member: "vanished"));
      await settleIo(tester);

      await scrollTo(tester, find.text("Address to"));
      expect(find.text("@vanished (deleted)"), findsOneWidget);
      expect(
        find.textContaining("a fire will reach the whole room"),
        findsOneWidget,
      );

      // Keeping is choosing it again; the stored record is not cleared
      // behind the user's back.
      await tester.tap(memberDropdown());
      await settleIo(tester);
      await tester.tap(find.text("@vanished (deleted)").last);
      await settleIo(tester);
      await _save(tester);

      expect(app.container.read(triggersProvider).single.member, "vanished");
    });
  });

  testWidgets("tapping a finished notification opens the chat it ran in", (
    tester,
  ) async {
    final alarms = FakeReminderAlarms();
    final app = TestApp.create(reminderAlarms: alarms);
    addTearDown(app.dispose);
    useWindow(tester, const Size(400, 900));
    final chat = await io(tester, () => app.seedChat());
    // Warm what the claim handler reads: under the fake clock a first read
    // would be real file I/O nobody pumps for.
    await io(tester, () => app.container.read(chatListProvider.future));

    await app.pump(
      tester,
      const IncomingTriggerOpen(child: Scaffold(body: Text("whatever was up"))),
      settle: false,
    );
    expect(app.container.read(selectedChatIdProvider), isNull);
    alarms.tap(chat.state.id);
    await settleIo(tester);

    expect(app.container.read(selectedChatIdProvider), chat.state.id);
  });
}
