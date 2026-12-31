import "dart:convert";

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
      app.storedSettings.autoUpdate,
      isTrue,
      reason: "on is the default, and what nothing written means",
    );

    await tester.tap(find.text("Automatically update"));
    await settleIo(tester);

    expect(app.storedSettings.autoUpdate, isFalse);

    await tester.tap(find.text("Automatically update"));
    await settleIo(tester);

    expect(app.storedSettings.autoUpdate, isTrue);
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
    expect(app.storedSettings.updateIndicators, isTrue);

    await tester.tap(find.text("Update Indicators"));
    await settleIo(tester);

    expect(app.storedSettings.updateIndicators, isFalse);

    await tester.tap(find.text("Update Indicators"));
    await settleIo(tester);

    expect(app.storedSettings.updateIndicators, isTrue);
    // Back on is not written; the clearing keeps its stamp, so another device
    // holding the off value learns it went back.
    final saved =
        jsonDecode(app.config.documents.read(app.config.settingsFile)!)
            as Map<String, dynamic>;
    expect(saved.containsKey("updateIndicators"), isFalse);
    expect(saved["modified"], contains("updateIndicators"));
  });

  /// The Update section with Check Now pressed, over a host answering
  /// [outcome]; the host is the witness of the press.
  Future<FakeAppUpdateHost> tapCheckNow(
    WidgetTester tester, {
    required UpdateOutcome outcome,
    bool indicators = true,
  }) async {
    final host = FakeAppUpdateHost(available: true)..outcome = outcome;
    app = TestApp.create(updateHost: host);
    await io(
      tester,
      () => app.seedSettings(
        AppSettings(licenceAccepted: true, updateIndicators: indicators),
      ),
    );
    await pumpSettings(tester, app, SettingsCategory.general);
    await scrollTo(tester, find.text("Check Now"));

    await tester.tap(find.text("Check Now"));
    await settleIo(tester);
    return host;
  }

  testWidgets("Check Now runs the check and says it is up to date", (
    tester,
  ) async {
    final host = await tapCheckNow(tester, outcome: UpdateOutcome.upToDate);

    expect(host.checks, 1);
    expect(find.text("Entoli is up to date."), findsOneWidget);
  });

  testWidgets("Check Now says where this build cannot update itself", (
    tester,
  ) async {
    await tapCheckNow(tester, outcome: UpdateOutcome.unavailable);

    expect(find.text("This build cannot update itself."), findsOneWidget);
  });

  testWidgets("an update Check Now finds is the indicator's to say", (
    tester,
  ) async {
    final host = await tapCheckNow(tester, outcome: UpdateOutcome.updated);

    expect(host.checks, 1);
    expect(find.text("Entoli is up to date."), findsNothing);
    expect(find.text("This build cannot update itself."), findsNothing);
  });

  testWidgets("with the indicators off, Check Now says the update is in", (
    tester,
  ) async {
    await tapCheckNow(
      tester,
      outcome: UpdateOutcome.updated,
      indicators: false,
    );

    expect(
      find.text("Update completed. New version will launch next time."),
      findsOneWidget,
    );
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
    expect(app.storedSettings.updateIndicators, isTrue);
  });
}
