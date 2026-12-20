import "package:entoli_app/app/cephalon/cephalon_slots.dart";
import "package:entoli_app/providers.dart";
import "package:entoli_app/app/settings/model_roles.dart" show classifierSlot;
import "package:entoli_app/ui/settings/llm_settings.dart" show ClassifierChoice;
import "package:entoli_app/ui/settings/scoped.dart" show ScopedModel;
import "package:entoli_app/ui/settings/settings_category.dart";
import "package:entoli_app/ui/settings/settings_page.dart";
import "package:entoli_core/model/cephalon/cephalon_style.dart";
import "package:entoli_core/model/cephalon/desktop_host.dart";
import "package:entoli_core/model/permission.dart" show ApproveMode;
import "package:flutter/material.dart";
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

  /// What the desktop is driven with, the classifier's field beside it.
  final driving = find.byWidgetPredicate(
    (w) => w is ScopedModel && w.keys != classifierSlot.keys,
  );
  ScopedModel modelField(WidgetTester tester) =>
      tester.widget<ScopedModel>(driving);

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
    expect(driving, findsOneWidget);
    expect(find.byType(ClassifierChoice), findsOneWidget);
    expect(modelField(tester).keys, cephalonVideoSlot.keys);
  });

  testWidgets("the classifier decides unless told otherwise", (tester) async {
    await pumpCephalon(tester);
    expect(find.textContaining("No classifier model is set"), findsOneWidget);
    await io(
      tester,
      () => app.container
          .read(appSettingsProvider.notifier)
          .edit((s) => s.classifierProviderId = "judge"),
    );
    await settleIo(tester);
    final field = find.byType(DropdownButtonFormField<ApproveMode?>);
    await scrollTo(tester, field);
    ApproveMode mode() =>
        app.container.read(appSettingsProvider).cephalonApproveMode;
    expect(mode(), ApproveMode.auto);
    expect(find.textContaining("by the control it is on"), findsOneWidget);

    for (final (said, picked) in [
      ("Ask every time", ApproveMode.ask),
      ("Classifier decides", ApproveMode.auto),
      ("Don't ask", ApproveMode.never),
    ]) {
      await tester.tap(field);
      await settleIo(tester);
      await tester.tap(find.textContaining(said).last);
      await settleIo(tester);
      expect(mode(), picked);
    }
    // The chat's own approvals are another setting.
    expect(
      app.container.read(appSettingsProvider).approveMode,
      isNot(ApproveMode.never),
    );
  });

  testWidgets("Grant asks the system, and what is granted there shows "
      "with no return to the app", (tester) async {
    await pumpCephalon(tester);
    await scrollTo(tester, find.text("Accessibility and input"));
    expect(find.text("Granted"), findsOneWidget);

    await tester.tap(find.text("Grant"));
    await settleIo(tester);
    expect(host.requested, [DesktopPermission.input]);

    host.input = true;
    await tester.pump(const Duration(seconds: 1));
    await settleIo(tester);

    expect(find.text("Granted"), findsNWidgets(2));
    expect(find.text("Grant"), findsNothing);
  });

  testWidgets("the shortcut is listed, read-only, under Shortcuts", (
    tester,
  ) async {
    useWindow(tester, const Size(1200, 1600));
    await pumpSettings(tester, app, SettingsCategory.shortcuts);
    await settleIo(tester);

    final row = find.widgetWithText(ListTile, "Bring Cephalon's bar forward");
    await scrollTo(tester, row);
    expect(row, findsOneWidget);
    expect(tester.widget<ListTile>(row).onTap, isNull);
  });
}
