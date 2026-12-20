import "package:entoli_app/app/cephalon/cephalon_slots.dart";
import "package:entoli_app/providers.dart";
import "package:entoli_app/ui/settings/scoped.dart" show ScopedModel;
import "package:entoli_app/ui/settings/settings_category.dart";
import "package:entoli_app/ui/settings/settings_page.dart";
import "package:entoli_app/ui/widgets/prompted_row.dart";
import "package:entoli_core/model/cephalon/cephalon_style.dart";
import "package:entoli_core/model/cephalon/desktop_host.dart";
import "package:entoli_core/model/permission.dart"
    show ApproveMode, approveModeLabels;
import "package:entoli_core/model/l10n/translation.dart" show englishWords;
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

  testWidgets("auto can be picked once there is a classifier", (tester) async {
    await pumpCephalon(tester);
    await io(
      tester,
      () => app.container
          .read(appSettingsProvider.notifier)
          .edit((s) => s.classifierProviderId = "judge"),
    );
    await settleIo(tester);
    final field = find.byType(DropdownButtonFormField<ApproveMode?>);
    await scrollTo(tester, field);
    await tester.tap(field);
    await settleIo(tester);
    await tester.tap(
      find.text(approveModeLabels[ApproveMode.auto]!.said(englishWords)).last,
    );
    await settleIo(tester);

    expect(
      app.container.read(appSettingsProvider).cephalonApproveMode,
      ApproveMode.auto,
    );
    expect(find.textContaining("by the control it is on"), findsOneWidget);
  });

  testWidgets("a permission granted in the system's settings shows with no "
      "return to the app", (tester) async {
    await pumpCephalon(tester);
    await scrollTo(tester, find.text("Accessibility and input"));
    expect(find.text("Granted"), findsOneWidget);

    host.input = true;
    await tester.pump(const Duration(seconds: 1));
    await settleIo(tester);

    expect(find.text("Granted"), findsNWidgets(2));
    expect(find.text("Grant"), findsNothing);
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

  testWidgets("has no shortcut of its own", (tester) async {
    await pumpCephalon(tester);

    expect(find.byType(PromptedRow), findsNothing);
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
