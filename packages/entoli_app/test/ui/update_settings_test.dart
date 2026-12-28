import "dart:convert";

import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_app/ui/settings/settings_category.dart";

import "../fakes.dart";
import "../harness.dart";

/// General's Update section: the row exists where a platform half does, and the
/// switch writes only when off.
void main() {
  late TestApp app;
  tearDown(() => app.dispose());

  testWidgets("the row is drawn where a platform half exists", (tester) async {
    app = TestApp.create(updateHost: FakeAppUpdateHost(available: true));
    await pumpSettings(tester, app, SettingsCategory.general);

    await scrollTo(tester, find.text("Automatically update"));

    expect(find.text("Automatically update"), findsOneWidget);
    expect(find.text("Update Indicators"), findsOneWidget);
    expect(find.text("Update"), findsOneWidget);
  });

  testWidgets("and nowhere a platform half does not", (tester) async {
    app = TestApp.create();
    await pumpSettings(tester, app, SettingsCategory.general);

    // The section sits past the last row, so reaching that row is reaching
    // everything the list has.
    await scrollTo(tester, find.text("Delete all chats"));

    expect(find.text("Automatically update"), findsNothing);
    expect(find.text("Update Indicators"), findsNothing);
    expect(find.text("Update"), findsNothing);
  });

  testWidgets("the switch is the setting, written only when off", (
    tester,
  ) async {
    app = TestApp.create(updateHost: FakeAppUpdateHost(available: true));
    await pumpSettings(tester, app, SettingsCategory.general);
    await scrollTo(tester, find.text("Automatically update"));
    expect(
      AppSettings.load(app.config).autoUpdate,
      isTrue,
      reason: "on is the default, and what nothing written means",
    );

    await tester.tap(find.text("Automatically update"));
    await settleIo(tester);

    expect(AppSettings.load(app.config).autoUpdate, isFalse);

    await tester.tap(find.text("Automatically update"));
    await settleIo(tester);

    expect(AppSettings.load(app.config).autoUpdate, isTrue);
    // Back on is not written: an absent key reads as on, as every
    // off-defaulting bool here does. The clearing keeps its stamp, so another
    // device holding the off value learns it went back.
    final saved =
        jsonDecode(app.config.documents.read(app.config.settingsFile)!)
            as Map<String, dynamic>;
    expect(saved.containsKey("autoUpdate"), isFalse);
    expect(saved["modified"], contains("autoUpdate"));
  });

  testWidgets("update indicators is on by default and written only when off", (
    tester,
  ) async {
    app = TestApp.create(updateHost: FakeAppUpdateHost(available: true));
    await pumpSettings(tester, app, SettingsCategory.general);
    await scrollTo(tester, find.text("Update Indicators"));
    expect(AppSettings.load(app.config).updateIndicators, isTrue);

    await tester.tap(find.text("Update Indicators"));
    await settleIo(tester);

    expect(AppSettings.load(app.config).updateIndicators, isFalse);

    await tester.tap(find.text("Update Indicators"));
    await settleIo(tester);

    expect(AppSettings.load(app.config).updateIndicators, isTrue);
    // Back on is not written; the clearing keeps its stamp, so another device
    // holding the off value learns it went back.
    final saved =
        jsonDecode(app.config.documents.read(app.config.settingsFile)!)
            as Map<String, dynamic>;
    expect(saved.containsKey("updateIndicators"), isFalse);
    expect(saved["modified"], contains("updateIndicators"));
  });

  testWidgets("update indicators is dead while automatically update is off", (
    tester,
  ) async {
    app = TestApp.create(updateHost: FakeAppUpdateHost(available: true));
    await pumpSettings(tester, app, SettingsCategory.general);
    await scrollTo(tester, find.text("Update Indicators"));
    expect(
      switchOn(tester, settingSwitch("Update Indicators")).onChanged,
      isNotNull,
    );

    await tester.tap(find.text("Automatically update"));
    await settleIo(tester);

    expect(
      switchOn(tester, settingSwitch("Update Indicators")).onChanged,
      isNull,
    );
    expect(AppSettings.load(app.config).updateIndicators, isTrue);
  });
}
