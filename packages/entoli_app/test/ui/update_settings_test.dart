import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/app_update.dart";
import "package:entoli_app/ui/settings/settings_category.dart";

import "../fakes.dart";
import "../harness.dart";

/// General's Update section: the row exists where a platform half does, the
/// switch writes only when off, and Check Now asks the platform half.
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
    // off-defaulting bool here does.
    expect(
      app.config.documents.read(app.config.settingsFile),
      isNot(contains("autoUpdate")),
    );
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
    expect(
      app.config.documents.read(app.config.settingsFile),
      isNot(contains("updateIndicators")),
    );
  });

  testWidgets("Check Now runs the check and says it is up to date", (
    tester,
  ) async {
    final host = FakeAppUpdateHost(available: true);
    app = TestApp.create(updateHost: host);
    await pumpSettings(tester, app, SettingsCategory.general);
    await scrollTo(tester, find.text("Check Now"));

    await tester.tap(find.text("Check Now"));
    await settleIo(tester);

    expect(host.checks, 1);
    expect(find.text("Entoli is up to date."), findsOneWidget);
  });

  testWidgets("Check Now says where this build cannot update itself", (
    tester,
  ) async {
    final host = FakeAppUpdateHost(available: true)
      ..outcome = UpdateOutcome.unavailable;
    app = TestApp.create(updateHost: host);
    await pumpSettings(tester, app, SettingsCategory.general);
    await scrollTo(tester, find.text("Check Now"));

    await tester.tap(find.text("Check Now"));
    await settleIo(tester);

    expect(find.text("This build cannot update itself."), findsOneWidget);
  });

  testWidgets("an update Check Now finds is the indicator's to say", (
    tester,
  ) async {
    final host = FakeAppUpdateHost(available: true)
      ..outcome = UpdateOutcome.updated;
    app = TestApp.create(updateHost: host);
    await pumpSettings(tester, app, SettingsCategory.general);
    await scrollTo(tester, find.text("Check Now"));

    await tester.tap(find.text("Check Now"));
    await settleIo(tester);

    expect(host.checks, 1);
    expect(find.text("Entoli is up to date."), findsNothing);
    expect(find.text("This build cannot update itself."), findsNothing);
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

    await scrollTo(tester, find.text("Automatically update"));
    await tester.tap(find.text("Automatically update"));
    await settleIo(tester);

    await scrollTo(tester, find.text("Update Indicators"));
    expect(
      switchOn(tester, settingSwitch("Update Indicators")).onChanged,
      isNull,
    );
    expect(AppSettings.load(app.config).updateIndicators, isTrue);
  });
}
