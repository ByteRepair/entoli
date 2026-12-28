import "package:entoli_app/app/update_indicator.dart";
import "package:entoli_app/providers.dart";
import "package:entoli_app/ui/app_shell.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/app_update.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/view/widgets/notice.dart";
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";

import "../harness.dart";

void main() {
  late TestApp app;
  tearDown(() => app.dispose());

  Future<void> pumpShell(WidgetTester tester, {bool indicators = true}) async {
    app = TestApp.create();
    useWindow(tester, const Size(1200, 800));
    await io(
      tester,
      () => app.seedSettings(
        AppSettings(licenceAccepted: true, updateIndicators: indicators),
      ),
    );
    await app.pump(tester, const AppShell());
    await tester.pump();
  }

  void report(UpdateStatus status) =>
      app.container.read(updateStatusProvider.notifier).report(status);

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pumpAndSettle();
  }

  testWidgets("an update shows at the top and stays until dismissed", (
    tester,
  ) async {
    await pumpShell(tester);
    report(const UpdateStatus(UpdateStage.downloading, progress: 0.25));
    await settle(tester);

    expect(find.text("New update found, updating..."), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      0.25,
    );

    await tester.tap(find.text("New update found, updating..."));
    await tester.pumpAndSettle();
    expect(
      find.text("New update found, updating..."),
      findsOneWidget,
      reason: "a tap does not dismiss it",
    );

    await tester.pump(const Duration(seconds: 20));
    expect(
      find.text("New update found, updating..."),
      findsOneWidget,
      reason: "it has no timer",
    );
  });

  testWidgets("it says the update completed once in place", (tester) async {
    await pumpShell(tester);
    report(const UpdateStatus(UpdateStage.downloading, progress: 0.4));
    await settle(tester);

    report(const UpdateStatus(UpdateStage.done, progress: 1));
    await settle(tester);

    expect(find.text("New update found, updating..."), findsNothing);
    expect(
      find.text("Update completed. New version will launch next time."),
      findsOneWidget,
    );
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      1,
    );
  });

  testWidgets("closing it keeps it away for the rest of the update", (
    tester,
  ) async {
    await pumpShell(tester);
    report(const UpdateStatus(UpdateStage.downloading, progress: 0.2));
    await settle(tester);

    await tester.tap(find.byTooltip("Close"));
    await tester.pumpAndSettle();
    expect(find.text("New update found, updating..."), findsNothing);

    report(const UpdateStatus(UpdateStage.downloading, progress: 0.8));
    await settle(tester);
    expect(find.text("New update found, updating..."), findsNothing);

    report(const UpdateStatus(UpdateStage.done, progress: 1));
    await settle(tester);
    expect(
      find.text("Update completed. New version will launch next time."),
      findsNothing,
    );
  });

  testWidgets("an upward swipe dismisses it", (tester) async {
    await pumpShell(tester);
    report(const UpdateStatus(UpdateStage.downloading, progress: 0.3));
    await settle(tester);

    await tester.drag(
      find.text("New update found, updating..."),
      const Offset(0, -300),
    );
    await tester.pumpAndSettle();

    expect(find.text("New update found, updating..."), findsNothing);
  });

  testWidgets("the setting hides the indicator", (tester) async {
    await pumpShell(tester, indicators: false);
    report(const UpdateStatus(UpdateStage.downloading, progress: 0.3));
    await settle(tester);

    expect(find.text("New update found, updating..."), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  testWidgets("another notice does not end the update indicator", (
    tester,
  ) async {
    await pumpShell(tester);
    report(const UpdateStatus(UpdateStage.downloading, progress: 0.2));
    await settle(tester);

    notify(tester.element(find.byType(AppShell)), "Copied");
    await settle(tester);
    expect(find.text("Copied"), findsOneWidget);

    report(const UpdateStatus(UpdateStage.downloading, progress: 0.4));
    await settle(tester);
    expect(find.text("New update found, updating..."), findsOneWidget);

    report(const UpdateStatus(UpdateStage.done, progress: 1));
    await settle(tester);
    expect(
      find.text("Update completed. New version will launch next time."),
      findsOneWidget,
    );
  });

  testWidgets("turning the setting off and on brings it back", (tester) async {
    await pumpShell(tester);
    report(const UpdateStatus(UpdateStage.downloading, progress: 0.2));
    await settle(tester);
    await tester.tap(find.byTooltip("Close"));
    await tester.pumpAndSettle();
    expect(find.text("New update found, updating..."), findsNothing);

    Future<void> set(bool on) => app.container
        .read(appSettingsProvider.notifier)
        .put(SettingKeys.updateIndicators, on);
    await io(tester, () => set(false));
    await io(tester, () => set(true));
    await settle(tester);

    expect(find.text("New update found, updating..."), findsOneWidget);
  });

  testWidgets("a failed update takes the notice away", (tester) async {
    await pumpShell(tester);
    report(const UpdateStatus(UpdateStage.downloading, progress: 0.2));
    await settle(tester);

    report(const UpdateStatus(UpdateStage.failed));
    await settle(tester);

    expect(find.text("New update found, updating..."), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });
}
