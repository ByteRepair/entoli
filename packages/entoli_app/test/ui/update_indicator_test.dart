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

  testWidgets("the bar says how much has arrived, on its right", (
    tester,
  ) async {
    await pumpShell(tester);
    report(
      UpdateStatus(
        UpdateStage.downloading,
        progress: 0.033,
        received: 6 << 20,
        total: 180 << 20,
      ),
    );
    await settle(tester);

    final label = find.text("6MB/180MB (3%)");
    expect(label, findsOneWidget);
    expect(
      tester.getRect(label).left,
      greaterThan(tester.getRect(find.byType(LinearProgressIndicator)).right),
      reason: "it sits beside the bar, not over it",
    );
  });

  testWidgets("the close button is in the card's top right corner", (
    tester,
  ) async {
    await pumpShell(tester);
    report(const UpdateStatus(UpdateStage.downloading, progress: 0.2));
    await settle(tester);

    final close = tester.getRect(find.byTooltip("Close"));
    final message = tester.getRect(find.text("New update found, updating..."));
    expect(
      close.right,
      greaterThan(tester.getRect(find.byType(LinearProgressIndicator)).right),
      reason: "anchored to the card, not to the end of the words",
    );
    expect(close.top, lessThan(message.center.dy));
  });

  testWidgets(
    "a completed update stays five seconds and then takes itself away",
    (tester) async {
      await pumpShell(tester);
      report(const UpdateStatus(UpdateStage.downloading, progress: 0.4));
      await settle(tester);
      report(const UpdateStatus(UpdateStage.done, progress: 1));
      await settle(tester);
      const done = "Update completed. New version will launch next time.";
      expect(find.text(done), findsOneWidget);

      await tester.pump(const Duration(seconds: 4));
      expect(find.text(done), findsOneWidget, reason: "it lingers");

      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text(done), findsNothing, reason: "then it goes on its own");
    },
  );

  testWidgets("a download after a finished one is a new update", (
    tester,
  ) async {
    await pumpShell(tester);
    report(const UpdateStatus(UpdateStage.downloading, progress: 0.4));
    await settle(tester);
    report(const UpdateStatus(UpdateStage.done, progress: 1));
    await settle(tester);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(
      find.text("Update completed. New version will launch next time."),
      findsNothing,
    );

    report(const UpdateStatus(UpdateStage.downloading, progress: 0.1));
    await settle(tester);
    expect(
      find.text("New update found, updating..."),
      findsOneWidget,
      reason: "the last one being dismissed does not silence this one",
    );
  });

  testWidgets("a download under way outlives the last update's clock", (
    tester,
  ) async {
    await pumpShell(tester);
    report(const UpdateStatus(UpdateStage.downloading, progress: 0.4));
    await settle(tester);
    report(const UpdateStatus(UpdateStage.done, progress: 1));
    await settle(tester);

    // The next check begins while the finished one still lingers.
    await tester.pump(const Duration(seconds: 2));
    report(const UpdateStatus(UpdateStage.downloading, progress: 0.1));
    await settle(tester);

    await tester.pump(const Duration(seconds: 5));
    expect(
      find.text("New update found, updating..."),
      findsOneWidget,
      reason: "a finish that already happened has no clock on this one",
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
