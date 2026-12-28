import "dart:io";

import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;
import "package:entoli_browser/entoli_browser.dart";
import "package:entoli_core/model/agent_browser.dart";
import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_app/providers.dart";
import "package:entoli_app/ui/settings/settings_category.dart";

import "../harness.dart";

void main() {
  late TestApp app;

  tearDown(() => app.dispose());

  // Android's browser is the app's WebView: a switch, on by default, with
  // nothing to pick, no window to show and no Helium to download.
  testWidgets("Android turns the WebView on and off rather than picking a "
      "browser", (tester) async {
    app = TestApp.create(
      browser: (config) => WebViewBrowser(
        picked: () =>
            settingsIn(config).appAt(SettingsOrigin.here).agentBrowser,
        embedded: HeliumDownload(p.join(config.dataDir, "browser")),
        webViews: const MethodChannel("agent_chat/browser"),
      ),
    );
    useWindow(tester, const Size(1200, 1600));
    await pumpSettings(tester, app, SettingsCategory.agentBrowser);

    expect(find.text("Show the browser window"), findsNothing);
    expect(find.text("Close an idle browser tab after"), findsNothing);
    expect(find.text("Embedded browser"), findsNothing);
    final browser = app.container.read(agentBrowserProvider);
    expect(browser.configured, isTrue);
    expect(
      app.container.read(appSettingsProvider).agentBrowserApproval,
      BrowserApproval.classifier,
    );
    expect(find.text("Classifier decides"), findsWidgets);

    await tester.tap(find.text("Let the agent use a browser"));
    await tester.pumpAndSettle();
    // The switch is a write to the document; what reads the file sees it once
    // it is saved.
    await settleIo(tester);
    expect(browser.configured, isFalse);
    // Off is written, since unset is on.
    expect(app.container.read(appSettingsProvider).agentBrowser, browserOffId);

    await tester.tap(find.text("Let the agent use a browser"));
    await tester.pumpAndSettle();
    await settleIo(tester);
    expect(browser.configured, isTrue);
  });

  testWidgets("a desktop's idle browser timeout is a setting", (tester) async {
    app = TestApp.create(
      browser: (config) => DesktopBrowser(
        browserDir: p.join(config.dataDir, "browser"),
        picked: () => Platform.resolvedExecutable,
        visible: () =>
            settingsIn(config).appAt(SettingsOrigin.here).agentBrowserVisible,
        environment: () => const {},
        embedded: HeliumDownload(p.join(config.dataDir, "browser")),
      ),
    );
    useWindow(tester, const Size(1200, 1600));
    await pumpSettings(tester, app, SettingsCategory.agentBrowser);

    expect(find.text("Close an idle browser tab after"), findsOneWidget);
    expect(
      app.container.read(appSettingsProvider).agentBrowserIdle,
      BrowserIdle.tenMinutes,
    );

    await tester.tap(find.byType(DropdownButtonFormField<BrowserIdle?>));
    await tester.pumpAndSettle();
    await tester.tap(find.text("30 minutes").last);
    await tester.pumpAndSettle();
    // The pick is a write to the document; the notifier follows it once the
    // file is saved.
    await settleIo(tester);
    expect(
      app.container.read(appSettingsProvider).agentBrowserIdle,
      BrowserIdle.thirtyMinutes,
    );
  });
}
