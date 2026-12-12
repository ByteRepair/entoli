import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";

import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/app_theme.dart";
import "package:entoli_core/view/edition.dart";
// Named, since the library's own `main` would otherwise be in scope beside the
// test's.
import "package:entoli_app/app_root.dart" show AgentChatApp;
import "package:entoli_app/providers.dart";

import "../harness.dart";

void main() {
  late TestApp app;

  setUp(() => app = TestApp.create());
  tearDown(() => app.dispose());

  SegmentedButton<AppTheme> field(WidgetTester tester) =>
      tester.widget(find.byType(SegmentedButton<AppTheme>));

  /// What the page is drawing as chosen, rather than what the file says.
  AppTheme shown(WidgetTester tester) => field(tester).selected.single;

  Future<MaterialApp> pumpApp(WidgetTester tester) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: app.container,
        child: AgentChatApp(onExit: () async {}),
      ),
    );
    await settleIo(tester);
    return tester.widget<MaterialApp>(find.byType(MaterialApp));
  }

  group("the theme setting", () {
    testWidgets("picking one persists it", (tester) async {
      await pumpAppearance(tester, app);

      await tester.tap(find.text(AppTheme.dark.label.english));
      await settleIo(tester);

      expect(AppSettings.load(app.config).appTheme, AppTheme.dark);
      expect(shown(tester), AppTheme.dark);
    });

    testWidgets("the choice survives a restart", (tester) async {
      app.seedSettings(AppSettings(appTheme: AppTheme.light));
      await pumpAppearance(tester, app);

      expect(shown(tester), AppTheme.light);
    });
  });

  group("what the app draws", () {
    testWidgets("both palettes are built, and the setting picks between them", (
      tester,
    ) async {
      app.seedSettings(AppSettings(appTheme: AppTheme.dark));
      final materialApp = await pumpApp(tester);

      expect(materialApp.themeMode, ThemeMode.dark);
      expect(materialApp.theme?.brightness, Brightness.light);
      expect(materialApp.darkTheme?.brightness, Brightness.dark);
    });

    testWidgets("changing it re-themes without a restart", (tester) async {
      await pumpApp(tester);

      await io(
        tester,
        () => app.container
            .read(appSettingsProvider.notifier)
            .setAppTheme(AppTheme.dark),
      );
      // A pump, not a settle: the config is right on the next build, and
      // settling would sit through Material's 200ms theme cross-fade.
      await tester.pump();

      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        ThemeMode.dark,
      );
    });
  });

  group("Morning Edition", () {
    testWidgets("is the palette in both brightnesses, with nothing seeded", (
      tester,
    ) async {
      final materialApp = await pumpApp(tester);

      expect(materialApp.theme?.colorScheme, MorningEdition.light.scheme);
      expect(materialApp.darkTheme?.colorScheme, MorningEdition.dark.scheme);
      expect(
        materialApp.theme?.extension<Edition>(),
        MorningEdition.light.edition,
      );
    });

    testWidgets("Appearance offers light, dark and auto, and no palette", (
      tester,
    ) async {
      await pumpAppearance(tester, app);

      for (final theme in AppTheme.values) {
        expect(find.text(theme.label.english), findsOneWidget);
      }
      expect(find.text("Auto"), findsOneWidget);
      expect(find.text("Corners"), findsNothing);
      expect(find.text("Custom colours"), findsNothing);
    });

    test("a settings file holding the old palette still reads", () async {
      await app.config.documents.write(
        app.config.settingsFile,
        '{"appTheme":"dark","primaryColour":"teal","cornerRadius":"large"}',
      );

      expect(AppSettings.load(app.config).appTheme, AppTheme.dark);
    });
  });

  testWidgets("the chapter rail's button is on until switched off", (
    tester,
  ) async {
    expect(AppSettings.load(app.config).showChapterRailButton, isTrue);
    await pumpAppearance(tester, app);
    final row = find.text("Show chapter rail button on narrow displays");
    await scrollTo(tester, row);
    await tester.tap(row);
    await settleIo(tester);
    expect(AppSettings.load(app.config).showChapterRailButton, isFalse);
  });

  // The start page's chips are the one place a `/skill` or `@agent` is named
  // before its trigger is typed, so they are a switch rather than something
  // always on: a page that says nothing about the library is what a fresh
  // install opens. That the field survives a write to another one is the
  // icon's test's job above — `copy()` is the same mechanism for every field.
  group("the command chips", () {
    testWidgets("are offered off, and turning them on persists it", (
      tester,
    ) async {
      await pumpAppearance(tester, app);
      expect(AppSettings.load(app.config).showCommandChips, isFalse);

      await scrollTo(tester, find.text("Show command chips in start page"));
      await tester.tap(find.text("Show command chips in start page"));
      await settleIo(tester);

      expect(AppSettings.load(app.config).showCommandChips, isTrue);
    });
  });

  group("the stored name", () {
    test(
      "a file with no theme, or one this build cannot read, follows the system",
      () async {
        await app.config.documents.write(
          app.config.settingsFile,
          '{"approveMode":"ask"}',
        );
        expect(AppSettings.load(app.config).appTheme, AppTheme.system);

        await app.config.documents.write(
          app.config.settingsFile,
          '{"appTheme":"sepia"}',
        );
        expect(AppSettings.load(app.config).appTheme, AppTheme.system);
      },
    );
  });
}
