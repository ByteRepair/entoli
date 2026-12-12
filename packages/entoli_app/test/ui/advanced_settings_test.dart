import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/rootfs.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_app/providers.dart";
import "package:entoli_app/ui/settings/advanced_row.dart";
import "package:entoli_app/ui/settings/settings_category.dart";

import "../fakes.dart";
import "../harness.dart";

void main() {
  late TestApp app;

  // Left to the setting, which is what these tests are about.
  setUp(() => app = TestApp.create(showAdvanced: null));
  tearDown(() => app.dispose());

  AppSettings settings() => app.container.read(appSettingsProvider);
  AppSettingsNotifier notifier() =>
      app.container.read(appSettingsProvider.notifier);

  Finder resetIn(String row) => find.descendant(
    of: find.ancestor(of: find.text(row), matching: find.byType(AdvancedRow)),
    matching: find.byIcon(Icons.settings_backup_restore),
  );

  testWidgets("advanced settings are hidden until Show is on", (tester) async {
    useWindow(tester, const Size(1200, 1600));
    await pumpSettings(tester, app, SettingsCategory.llms);
    expect(find.text("LLM"), findsOneWidget);
    expect(find.text("Max steps per turn"), findsNothing);
    expect(find.text("Turns"), findsNothing);
    expect(find.text("Title LLM"), findsNothing);
    expect(tile("Terminal"), findsNothing);

    await io(tester, () => notifier().put(SettingKeys.showAdvanced, true));
    await settleIo(tester);
    await scrollTo(tester, find.text("Max steps per turn"));
    expect(find.text("Max steps per turn"), findsOneWidget);
    expect(tile("Terminal"), findsOneWidget);
  });

  testWidgets("General holds the switch, above the Danger Zone", (
    tester,
  ) async {
    useWindow(tester, const Size(1200, 1600));
    await pumpSettings(tester, app, SettingsCategory.general);
    await scrollTo(tester, find.text("Danger Zone"));
    expect(find.text("Advanced Settings"), findsOneWidget);
    expect(find.text("Environment"), findsNothing);

    await tester.tap(settingSwitch("Show"));
    await settleIo(tester);
    expect(settings().showAdvanced, isTrue);
    expect(find.text("Environment"), findsOneWidget);
  });

  testWidgets("a changed one stays, and its reset hides it and says so", (
    tester,
  ) async {
    useWindow(tester, const Size(1200, 1600));
    await io(tester, () => notifier().put(SettingKeys.turnMaxSteps, 100));
    await pumpSettings(tester, app, SettingsCategory.llms);
    await scrollTo(tester, find.text("Max steps per turn"));
    expect(find.text("Turns"), findsOneWidget);

    await tester.tap(resetIn("Max steps per turn"));
    await settleIo(tester);
    expect(settings().turnMaxSteps, isNull);
    expect(find.text("Max steps per turn"), findsNothing);
    expect(find.text("Turns"), findsNothing);
    expect(find.textContaining("is an advanced setting"), findsOneWidget);
  });

  testWidgets("a reset made elsewhere hides it and says so too", (
    tester,
  ) async {
    useWindow(tester, const Size(1200, 1600));
    await io(tester, () => notifier().put(SettingKeys.turnMaxSteps, 100));
    await pumpSettings(tester, app, SettingsCategory.llms);
    await scrollTo(tester, find.text("Max steps per turn"));

    await io(tester, () => notifier().put(SettingKeys.turnMaxSteps, null));
    await settleIo(tester);
    expect(find.text("Turns"), findsNothing);
    expect(find.textContaining("is an advanced setting"), findsOneWidget);
  });

  testWidgets("a row under a finger keeps its section until let go", (
    tester,
  ) async {
    useWindow(tester, const Size(1200, 1600));
    await io(tester, () => notifier().put(SettingKeys.turnMaxSteps, 100));
    await pumpSettings(tester, app, SettingsCategory.llms);
    await scrollTo(tester, find.text("Max steps per turn"));

    final finger = await tester.startGesture(
      tester.getCenter(find.text("Max steps per turn")),
    );
    await io(tester, () => notifier().put(SettingKeys.turnMaxSteps, null));
    await settleIo(tester);
    expect(find.text("Max steps per turn"), findsOneWidget);
    expect(find.text("Turns"), findsOneWidget);

    await finger.up();
    await settleIo(tester);
    expect(find.text("Turns"), findsNothing);
  });

  testWidgets("a screen reader counts only the sections drawn", (tester) async {
    useWindow(tester, const Size(1200, 1600));
    final semantics = tester.ensureSemantics();
    await pumpSettings(tester, app, SettingsCategory.memory);
    // The list's own node, above a row's.
    int count() {
      var node = tester.getSemantics(find.text("Auto memory"));
      while (node.scrollChildCount == null) {
        node = node.parent!;
      }
      return node.scrollChildCount!;
    }

    expect(count(), 1);

    await io(tester, () => notifier().put(SettingKeys.showAdvanced, true));
    await settleIo(tester);
    expect(count(), 2);
    semantics.dispose();
  });

  testWidgets("a held switch's reset clears it and hides it", (tester) async {
    useWindow(tester, const Size(1200, 1600));
    await io(
      tester,
      () => notifier().put(SettingKeys.instructionImports, false),
    );
    await pumpSettings(tester, app, SettingsCategory.memory);
    expect(find.text("Nested AGENTS.md"), findsNothing);

    await tester.tap(resetIn("Follow @file imports"));
    await settleIo(tester);
    expect(settings().instructionImports, isTrue);
    expect(find.text("Follow @file imports"), findsNothing);
  });

  testWidgets("a model role is changed only where it is not the app's pick", (
    tester,
  ) async {
    useWindow(tester, const Size(1200, 1600));
    await io(tester, () => notifier().upsertProvider(testProvider));
    await pumpSettings(tester, app, SettingsCategory.llms);
    expect(find.text("Title LLM"), findsNothing);

    // Off, while a provider suggests one, is the user's.
    await io(
      tester,
      () => notifier().putAll({
        SettingKeys.titleProviderId: null,
        SettingKeys.titleModelId: null,
      }),
    );
    await settleIo(tester);
    expect(find.text("Title LLM"), findsOneWidget);
  });

  testWidgets("Terminal is listed while the default project holds a rule", (
    tester,
  ) async {
    useWindow(tester, const Size(1200, 1600));
    await io(
      tester,
      () => app.container.read(projectSettingsProvider(null).notifier).putAll({
        SettingKeys.sandbox: false,
      }),
    );
    await pumpSettings(tester, app, SettingsCategory.general);
    expect(tile("Terminal"), findsOneWidget);
  });

  testWidgets("a key held at its default does not list Terminal", (
    tester,
  ) async {
    useWindow(tester, const Size(1200, 1600));
    await io(
      tester,
      () => app.container.read(projectSettingsProvider(null).notifier).putAll({
        SettingKeys.sandbox: true,
      }),
    );
    await pumpSettings(tester, app, SettingsCategory.general);
    expect(tile("Terminal"), findsNothing);
  });

  testWidgets("Terminal is listed on a phone with no Linux installed", (
    tester,
  ) async {
    app.dispose();
    app = TestApp.create(
      showAdvanced: null,
      linuxHost: const ProotLinux("arm64-v8a"),
    );
    useWindow(tester, const Size(1200, 1600));
    await pumpSettings(tester, app, SettingsCategory.general);
    expect(tile("Terminal"), findsOneWidget);
  });
}
