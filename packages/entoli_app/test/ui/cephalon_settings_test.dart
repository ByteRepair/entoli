import "package:entoli_app/app/cephalon/cephalon_seat.dart";
import "package:entoli_app/app/cephalon/cephalon_slots.dart";
import "package:entoli_core/agent/llm/providers/google.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_app/providers.dart";
import "package:entoli_app/ui/settings/scoped.dart" show ScopedModel;
import "package:entoli_app/ui/settings/settings_category.dart";
import "package:entoli_app/ui/settings/settings_page.dart";
import "package:entoli_app/ui/widgets/prompted_row.dart";
import "package:entoli_core/model/cephalon/cephalon_style.dart";
import "package:entoli_core/model/cephalon/desktop_host.dart";
import "package:entoli_core/model/permission.dart" show ApproveMode;
import "package:flutter/material.dart";
import "package:flutter/services.dart" show PlatformException;
import "package:flutter_test/flutter_test.dart";

import "../cephalon_fakes.dart";
import "../harness.dart";

void main() {
  late FakeDesktopHost host;
  late FakeHotkey hotkey;
  late TestApp app;

  setUp(() {
    host = FakeDesktopHost(screen: true, input: false);
    hotkey = FakeHotkey();
    app = TestApp.create(
      cephalon: fakeCephalon(host, FakeCephalonWindow(), hotkey),
    );
  });
  tearDown(() => app.dispose());

  Future<void> pumpCephalon(WidgetTester tester) async {
    useWindow(tester, const Size(1200, 1600));
    await pumpSettings(tester, app, SettingsCategory.cephalon);
    await settleIo(tester);
  }

  ScopedModel modelField(WidgetTester tester) =>
      tester.widget<ScopedModel>(find.byType(ScopedModel));

  testWidgets("is not offered where the desktop cannot be driven", (
    tester,
  ) async {
    app.dispose();
    app = TestApp.create();
    useWindow(tester, const Size(1200, 1600));
    await app.pump(tester, const SettingsPage());

    expect(tile("Cephalon"), findsNothing);
  });

  testWidgets("shows the model the picked style drives with", (tester) async {
    await pumpCephalon(tester);

    expect(
      app.container.read(appSettingsProvider).cephalonStyle,
      CephalonStyle.screenshots,
    );
    expect(modelField(tester).keys, cephalonVisionSlot.keys);

    await tester.tap(find.text("Live video"));
    await settleIo(tester);

    expect(
      app.container.read(appSettingsProvider).cephalonStyle,
      CephalonStyle.live,
    );
    expect(find.byType(ScopedModel), findsOneWidget);
    expect(modelField(tester).keys, cephalonVideoSlot.keys);
  });

  testWidgets("asks before every action unless told otherwise", (tester) async {
    await pumpCephalon(tester);
    final field = find.byType(DropdownButtonFormField<ApproveMode?>);
    await scrollTo(tester, field);
    expect(
      app.container.read(appSettingsProvider).cephalonApproveMode,
      ApproveMode.ask,
    );
    expect(find.textContaining("Every click and key press"), findsOneWidget);

    await tester.tap(field);
    await settleIo(tester);
    await tester.tap(find.textContaining("Run everything without asking").last);
    await settleIo(tester);

    expect(
      app.container.read(appSettingsProvider).cephalonApproveMode,
      ApproveMode.never,
    );
    // The chat's own approvals are another setting.
    expect(
      app.container.read(appSettingsProvider).approveMode,
      isNot(ApproveMode.never),
    );
  });

  testWidgets("says auto asks, since no classifier judges an action", (
    tester,
  ) async {
    await pumpCephalon(tester);
    await io(
      tester,
      () => app.container
          .read(appSettingsProvider.notifier)
          .edit(
            (s) => s
              ..classifierProviderId = "judge"
              ..cephalonApproveMode = ApproveMode.auto,
          ),
    );
    await settleIo(tester);
    await scrollTo(tester, find.byType(DropdownButtonFormField<ApproveMode?>));

    expect(find.textContaining("so auto asks before each one"), findsOneWidget);
    expect(find.textContaining("The classifier can also refuse"), findsNothing);
  });

  testWidgets("each permission reads as the system has it", (tester) async {
    await pumpCephalon(tester);
    await scrollTo(tester, find.text("Accessibility and input"));

    Finder row(DesktopPermission permission) =>
        find.byKey(ValueKey(permission));
    expect(
      find.descendant(
        of: row(DesktopPermission.screen),
        matching: find.text("Granted"),
      ),
      findsOneWidget,
    );
    final grant = find.descendant(
      of: row(DesktopPermission.input),
      matching: find.text("Grant"),
    );
    expect(grant, findsOneWidget);

    host.input = true;
    await tester.tap(grant);
    await settleIo(tester);

    expect(host.requested, [DesktopPermission.input]);
    expect(
      find.descendant(
        of: row(DesktopPermission.input),
        matching: find.text("Granted"),
      ),
      findsOneWidget,
    );
  });

  group("the shortcut", () {
    Future<void> type(WidgetTester tester, String shortcut) async {
      final row = find.descendant(
        of: find.byType(PromptedRow),
        matching: find.byType(ListTile),
      );
      await scrollTo(tester, row);
      await tester.tap(row);
      await settleIo(tester);
      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        shortcut,
      );
      await tester.tap(find.text("Save"));
      await settleIo(tester);
    }

    testWidgets("is saved once the system takes it", (tester) async {
      await pumpCephalon(tester);
      await type(tester, "Ctrl+Shift+K");

      expect(
        app.container.read(appSettingsProvider).cephalonHotkey,
        "ctrl+shift+k",
      );
      // Only tried: nothing is running to hold it.
      expect(hotkey.registered, isNull);
    });

    testWidgets("one another app holds is refused, and said", (tester) async {
      hotkey.refuse = PlatformException(code: "taken");
      await pumpCephalon(tester);
      await type(tester, "ctrl+shift+k");

      expect(app.container.read(appSettingsProvider).cephalonHotkey, isNull);
      expect(
        find.text("Another app already uses this shortcut. Pick another."),
        findsOneWidget,
      );
    });

    testWidgets("a running session keeps its own where one is refused", (
      tester,
    ) async {
      app.dispose();
      app = TestApp.create(
        cephalon: fakeCephalon(host, FakeCephalonWindow(), hotkey),
        cephalonDrivers: FakeCephalonDrivers(FakeCephalonDriver()),
      );
      final config = GoogleProvider.preset.copyWith(id: "google");
      final google = WatchingGoogle(config);
      final settings = AppSettings(llmProviders: [config])
        ..cephalonStyle = CephalonStyle.live;
      settings.doc
        ..set(SettingKeys.cephalonVideoProviderId, "google")
        ..set(SettingKeys.cephalonVideoModelId, google.liveModel);
      await tester.runAsync(() async {
        await app.seedSettings(settings);
        app.backend.providers = () => [google];
        await app.container.read(cephalonSeatProvider.notifier).open(null);
      });
      expect(hotkey.registered, "ctrl+alt+space");

      hotkey.taken.add("ctrl+shift+k");
      await pumpCephalon(tester);
      await type(tester, "ctrl+shift+k");

      expect(hotkey.registered, "ctrl+alt+space");
      expect(app.container.read(appSettingsProvider).cephalonHotkey, isNull);
      app.container.read(cephalonSeatProvider.notifier).close();
      await settleIo(tester);
    });
  });
}
