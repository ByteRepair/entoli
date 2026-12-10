import "package:agent_chat/app/l10n/language.dart";
import "package:agent_chat/main.dart" show AgentChatApp;
import "package:agent_chat/providers.dart";
import "package:agent_chat/ui/settings/settings_category.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/l10n/app_language.dart";
import "package:entoli_core/model/l10n/phrases.dart";
import "package:entoli_core/transcript/translation.dart";
import "package:entoli_core/view/translation.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";

import "../harness.dart";

void main() {
  late TestApp app;

  setUp(() => app = TestApp.create());
  tearDown(() => app.dispose());

  Future<void> pumpApp(WidgetTester tester) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: app.container,
        child: AgentChatApp(onExit: () async {}),
      ),
    );
    await settleIo(tester);
  }

  /// "Settings" as a page reads it and as what has no context does.
  (String, String) said(WidgetTester tester) => (
    tester.element(find.byType(Scaffold).first).tr(CommonPhrase.settings),
    app.container.read(translationProvider)(CommonPhrase.settings),
  );

  testWidgets("App Language is System until one is picked", (tester) async {
    await pumpSettings(tester, app, SettingsCategory.general);
    final field = find.byType(DropdownButtonFormField<AppLanguage?>);
    await scrollTo(tester, field);
    expect(
      app.container.read(appSettingsProvider).language,
      AppLanguage.system,
    );

    await tester.tap(field);
    await settleIo(tester);
    await tester.tap(find.text("Ελληνικά").last);
    await settleIo(tester);

    expect(AppSettings.load(app.config).language, AppLanguage.greek);
  });

  testWidgets("picking one changes what is on screen", (tester) async {
    await pumpApp(tester);
    expect(said(tester), ("Settings", "Settings"));

    await io(
      tester,
      () => app.container
          .read(appSettingsProvider.notifier)
          .edit((s) => s.language = AppLanguage.greek),
    );
    await settleIo(tester);

    expect(said(tester), ("Ρυθμίσεις", "Ρυθμίσεις"));
  });

  testWidgets("System follows the device", (tester) async {
    await pumpApp(tester);
    tester.platformDispatcher.localesTestValue = const [Locale("el")];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    await settleIo(tester);

    expect(app.container.read(languageProvider), AppLanguage.greek);
    expect(said(tester), ("Ρυθμίσεις", "Ρυθμίσεις"));
  });
}
