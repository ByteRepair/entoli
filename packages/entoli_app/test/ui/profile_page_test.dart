import "dart:convert";
import "dart:io";

import "package:flutter/gestures.dart" show kLongPressTimeout;
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/tone.dart";
import "package:entoli_app/providers.dart";
import "package:entoli_app/ui/profile/profile_page.dart";
import "package:entoli_app/ui/settings/profile_card.dart";
import "package:entoli_app/ui/settings/settings_category.dart";
import "package:entoli_app/ui/settings/settings_page.dart";
import "package:entoli_core/view/widgets/text_file_page.dart";

import "../harness.dart";

void main() {
  late TestApp app;

  setUp(() => app = TestApp.create());
  tearDown(() => app.dispose());

  /// A project's page pushed over a host, so Save has somewhere to go back
  /// to; the app's profile opened as Settings' category.
  Future<void> open(WidgetTester tester, {String? project}) async {
    // Tall enough for the whole page, the list being lazy.
    useWindow(tester, const Size(800, 2400));
    await app.pump(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => project == null
                ? openSettings(context, category: SettingsCategory.profile)
                : openProfile(context, project: project),
            child: const Text("host"),
          ),
        ),
      ),
    );
    await tester.tap(find.text("host"));
    await settleIo(tester);
  }

  Finder field(String label) => find.descendant(
    of: find.ancestor(of: find.text(label), matching: find.byType(Column)),
    matching: find.byType(TextField),
  );

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(FilledButton, "Save"));
    await settleIo(tester, least: 12);
  }

  testWidgets("what is typed is saved whole, and Settings stays", (
    tester,
  ) async {
    await open(tester);
    await tester.enterText(field("Name").first, "Ada");

    await tester.tap(promptPreview("General instructions"));
    await tester.pumpAndSettle();
    // Instructions offer no `/` or `@` menu: an `@` there is a file.
    expect(find.byTooltip("Insert"), findsNothing);
    typeInPrompt(tester, "Be brief.");
    await tester.pump();
    await tester.tap(
      find.descendant(
        of: find.byType(TextFilePage),
        matching: find.byTooltip("Save"),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text("Be brief."), findsOneWidget);

    await tester.tap(find.text(Tone.none.label.english));
    await tester.pumpAndSettle();
    await tester.tap(find.text(Tone.values.last.label.english).last);
    await tester.pumpAndSettle();

    await save(tester);
    expect(find.byType(ProfilePage), findsOneWidget);
    expect(find.text("Profile saved."), findsOneWidget);
    final settings = app.container.read(appSettingsProvider);
    expect(settings.profile?.name, "Ada");
    expect(settings.tone, Tone.values.last);
    expect(
      File(app.config.globalInstructionsFile).readAsStringSync(),
      "Be brief.",
    );
  });

  testWidgets("Save is off until there is an edit, and once it is saved", (
    tester,
  ) async {
    await open(tester);
    FilledButton button() =>
        tester.widget(find.widgetWithText(FilledButton, "Save"));
    expect(button().onPressed, isNull);

    await tester.enterText(field("Name").first, "Ada");
    await tester.pumpAndSettle();
    expect(button().onPressed, isNotNull);

    await save(tester);
    expect(button().onPressed, isNull);
  });

  testWidgets("what is typed while a save runs is still an edit", (
    tester,
  ) async {
    await open(tester);
    await tester.enterText(field("Name").first, "Ada");
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, "Save"));
    await tester.enterText(field("Profession").first, "Poet");
    await settleIo(tester, least: 12);

    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, "Save"),
    );
    expect(app.container.read(appSettingsProvider).profile?.name, "Ada");
    expect(button.onPressed, isNotNull);
  });

  testWidgets("Made using Entoli starts on, saves off, and Reset turns it on", (
    tester,
  ) async {
    await open(tester);
    bool shown() => tester
        .widget<Switch>(
          find.descendant(
            of: find.widgetWithText(ListTile, "Made using Entoli"),
            matching: find.byType(Switch),
          ),
        )
        .value;
    expect(find.text("Help spread the word."), findsOneWidget);
    expect(shown(), isTrue);

    await tester.tap(find.text("Made using Entoli"));
    await tester.pumpAndSettle();
    await save(tester);
    expect(app.container.read(appSettingsProvider).madeWithEntoli, isFalse);

    await tester.tap(find.byTooltip("Reset"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Reset").last);
    await tester.pumpAndSettle();
    expect(shown(), isTrue);
  });

  testWidgets("Reset asks before it empties the fields", (tester) async {
    await open(tester);
    await tester.enterText(field("Name").first, "Ada");
    await tester.tap(find.byTooltip("Reset"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Cancel"));
    await tester.pumpAndSettle();
    expect(find.text("Ada"), findsOneWidget);

    await tester.tap(find.byTooltip("Reset"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Reset").last);
    await tester.pumpAndSettle();
    expect(find.text("Ada"), findsNothing);
  });

  testWidgets("in Settings, another category with an edit asks first", (
    tester,
  ) async {
    useWindow(tester, const Size(1200, 800));
    await app.pump(tester, const SettingsPage());
    await tester.tap(find.byType(ProfileCard));
    await settleIo(tester);
    await tester.enterText(field("Name").first, "Ada");
    await tester.tap(tile("Providers"));
    await tester.pumpAndSettle();
    expect(find.text("Discard changes"), findsOneWidget);
    await tester.tap(find.text("Discard"));
    await settleIo(tester);
    expect(find.byType(ProfilePage), findsNothing);
  });

  testWidgets("leaving with an edit asks first", (tester) async {
    await open(tester);
    await tester.enterText(field("Name").first, "Ada");
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text("Discard changes"), findsOneWidget);
  });

  testWidgets("a date of birth not written as a date is refused", (
    tester,
  ) async {
    await open(tester);
    await tester.enterText(field("Date of birth").first, "last tuesday");
    await save(tester);
    expect(find.textContaining("YYYY-MM-DD"), findsWidgets);
    expect(find.byType(ProfilePage), findsOneWidget);
    expect(app.container.read(appSettingsProvider).profile, isNull);
  });

  testWidgets("the date of birth can be picked", (tester) async {
    await open(tester);
    await tester.tap(find.byTooltip("Pick date"));
    await tester.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsOneWidget);
    await tester.tap(find.text("OK"));
    await tester.pumpAndSettle();
    final text = tester
        .widget<TextField>(field("Date of birth").first)
        .controller!
        .text;
    expect(DateTime.tryParse(text), isNotNull);
  });

  testWidgets("a project's page is its instructions and its own answers", (
    tester,
  ) async {
    await io(tester, () => app.repo.createProject("work"));
    await open(tester, project: "work");
    expect(find.text("Project instructions"), findsOneWidget);
    expect(find.text("Name"), findsNothing);
    expect(find.textContaining(Tone.none.label.english), findsWidgets);
  });

  testWidgets(
    "a desktop links files in order, a missing one said and not opened",
    (tester) async {
      final claude = File("${app.config.dataDir}/../linked/CLAUDE.md")
        ..createSync(recursive: true)
        ..writeAsStringSync("rules");
      File(app.config.linkedInstructionsFile)
        ..createSync(recursive: true)
        ..writeAsStringSync(
          jsonEncode({
            "files": [claude.absolute.path, "/nowhere/GONE.md"],
          }),
        );
      await open(tester);
      expect(find.text("CLAUDE.md"), findsOneWidget);
      expect(find.text("Not found: /nowhere/GONE.md"), findsOneWidget);

      await tester.tap(find.text("GONE.md"));
      await settleIo(tester);
      expect(find.byType(TextFilePage), findsNothing);

      // Held, then dragged above the first.
      final gesture = await tester.startGesture(
        tester.getCenter(find.text("GONE.md")),
      );
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 100));
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy(const Offset(0, -10));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await tester.pumpAndSettle();

      await save(tester);
      final saved = await io(
        tester,
        () => app.container.read(linkedInstructionsStoreProvider).load(),
      );
      expect(saved.files, ["/nowhere/GONE.md", claude.absolute.path]);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets("a picked file is linked, and a linked file opens in the app", (
    tester,
  ) async {
    final notes = File("${app.config.dataDir}/../linked/NOTES.md")
      ..createSync(recursive: true)
      ..writeAsStringSync("notes");
    app.chooser.scriptedFiles = [notes.absolute.path];
    await open(tester);
    await tester.tap(find.text("Link files…"));
    await settleIo(tester);
    await tester.tap(find.text("NOTES.md"));
    await settleIo(tester);
    expect(find.byType(TextFilePage), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets("a project switches the user's files, and a row opens its file", (
    tester,
  ) async {
    File(app.config.globalInstructionsFile)
      ..createSync(recursive: true)
      ..writeAsStringSync("rules");
    await io(tester, () => app.repo.createProject("work"));
    await open(tester, project: "work");

    await tester.tap(find.byType(Switch).last);
    await tester.pump();
    await save(tester);
    final saved = await io(
      tester,
      () => app.container.read(linkedInstructionsStoreProvider).load(),
    );
    expect(saved.off["work"], {app.config.globalInstructionsFile});

    await open(tester, project: "work");
    await tester.tap(find.text(app.config.globalInstructionsFile));
    await settleIo(tester);
    expect(find.byType(TextFilePage), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets("off a desktop there is nothing to link", (tester) async {
    await open(tester);
    expect(find.text("Linked files"), findsNothing);
  });
}
