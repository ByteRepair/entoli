import "dart:io";

import "package:entoli_app/ui/settings/settings_category.dart";
import "package:entoli_app/ui/settings/settings_page.dart";
import "package:entoli_core/agent/integrations/email/email_integration.dart";
import "package:entoli_core/agent/integrations/files/external_files_integration.dart";
import "package:entoli_core/agent/integrations/integration.dart";
import "package:entoli_core/agent/integrations/messages/message_history_integration.dart";
import "package:entoli_core/agent/integrations/messages/messages_integration.dart";
import "package:entoli_core/agent/tools/agent_tool.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/settings/setting.dart"
    show SettingReach, StringCodec;
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";

import "../fakes.dart";
import "../harness.dart";

/// An integration granted as soon as it is asked.
class _Plain extends Integration {
  _Plain(this.kind, [this.children = const []]);

  @override
  final IntegrationKind kind;
  @override
  final List<Integration> children;
  var _now = ConnectorAccess.notAsked;

  @override
  Future<ConnectorAccess> access() async => _now;

  @override
  Future<ConnectorAccess> requestAccess() async =>
      _now = ConnectorAccess.granted;

  @override
  Future<void> openSystemSettings() async {}

  @override
  List<AgentTool> tools(ToolOffer offer) => const [];
}

/// An account the user signs in to, whose password is "right".
class _Account extends Integration with NeedsSettings {
  static const address = Setting(
    "address",
    StringCodec(),
    reach: SettingReach.thisDevice,
    sync: false,
  );
  static const password = Setting(
    "password",
    StringCodec(),
    reach: SettingReach.thisDevice,
    sync: false,
  );

  @override
  IntegrationKind get kind => emailKind;

  @override
  List<IntegrationField> get fields => const [
    IntegrationField(address, label: Verbatim("Email address")),
    IntegrationField(password, label: Verbatim("Password"), secret: true),
  ];

  @override
  Future<void> checkSettings(SettingsDocument values) async {
    if (values.read(password) != "right") {
      throw StateError("The server refused the password.");
    }
  }

  @override
  List<AgentTool> tools(ToolOffer offer) => const [];
}

/// External Files whose picker hands over [picks] in turn, and where a
/// folder named in [lost] no longer opens.
class _Files extends ExternalFilesIntegration {
  _Files(this.picks, {this.lost = const {}});

  final List<PickedFolder> picks;
  final Set<String> lost;

  @override
  Future<PickedFolder?> pickFolder() async => picks.removeAt(0);

  @override
  Future<bool> opens(PickedFolder folder) async => !lost.contains(folder.ref);

  @override
  Future<List<ExternalEntry>> list(ExternalPath folder) async => const [];

  @override
  Future<void> copyOut(ExternalPath from, String localPath) async {}

  @override
  Future<void> copyIn(String localPath, ExternalPath to) async {}
}

Finder switchOf(String label) => find.descendant(
  of: find.widgetWithText(ListTile, label),
  matching: find.byType(Switch),
);

void main() {
  late TestApp app;

  tearDown(() => app.dispose());

  Finder locationSwitch() => switchOf("Location");

  bool isOn(WidgetTester tester) =>
      tester.widget<Switch>(locationSwitch()).value;

  /// The page over the real temp disk: its rows are read and written
  /// outside the test's fake clock.
  Future<void> open(WidgetTester tester) async {
    await pumpSettings(tester, app, SettingsCategory.integrations);
    await settleUntil(
      tester,
      () => locationSwitch().evaluate().isNotEmpty,
      what: "the rows",
    );
  }

  testWidgets("a device with no integration has no page", (tester) async {
    app = TestApp.create();
    await app.pump(tester, const SettingsPage());
    expect(tile("Integrations"), findsNothing);
  });

  testWidgets("switching one on asks the system, and holds the grant", (
    tester,
  ) async {
    final location = FakeLocation();
    app = TestApp.create(integrations: [location]);
    await open(tester);
    expect(isOn(tester), isFalse);

    await tester.tap(locationSwitch());
    await settleUntil(tester, () => isOn(tester), what: "switched on");
    expect(location.asked, 1);
    expect(
      File(app.config.integrationsFile).readAsStringSync(),
      contains("location"),
    );

    await tester.tap(locationSwitch());
    await settleUntil(tester, () => !isOn(tester), what: "switched off");
  });

  testWidgets("a refusal for good offers the system's settings", (
    tester,
  ) async {
    final location = FakeLocation(now: ConnectorAccess.denied);
    app = TestApp.create(integrations: [location]);
    await open(tester);

    await tester.tap(locationSwitch());
    await settleUntil(
      tester,
      () => find.text("Location is off for Entoli").evaluate().isNotEmpty,
      what: "the refusal",
    );
    expect(location.asked, 0, reason: "the system will not ask again");

    await tester.tap(find.text("Open Settings"));
    await tester.pumpAndSettle();
    expect(location.settingsOpened, 1);
    expect(isOn(tester), isFalse);
  });

  testWidgets("a permission taken back says so, and can be switched off", (
    tester,
  ) async {
    final location = FakeLocation(now: ConnectorAccess.denied);
    app = TestApp.create(integrations: [location]);
    File(app.config.integrationsFile).writeAsStringSync('{"on":["location"]}');
    await open(tester);

    expect(isOn(tester), isTrue);
    expect(find.textContaining("no longer has access"), findsOneWidget);

    await tester.tap(locationSwitch());
    await settleUntil(tester, () => !isOn(tester), what: "switched off");
    expect(location.asked, 0);
  });

  testWidgets("a sub-integration waits under its parent until it is on", (
    tester,
  ) async {
    final messages = _Plain(messagesKind, [_Plain(messageHistoryKind)]);
    app = TestApp.create(integrations: [messages]);
    Finder row(String label) => switchOf(label);
    await pumpSettings(tester, app, SettingsCategory.integrations);
    await settleUntil(
      tester,
      () => row("Read Message History").evaluate().isNotEmpty,
      what: "the rows",
    );
    Switch history() => tester.widget<Switch>(row("Read Message History"));
    expect(history().onChanged, isNull);
    expect(find.textContaining("Works once Messages is on."), findsOneWidget);
    expect(
      tester.getTopLeft(find.text("Read Message History")).dx,
      greaterThan(tester.getTopLeft(find.text("Messages")).dx),
    );

    await tester.tap(row("Messages"));
    await settleUntil(
      tester,
      () => history().onChanged != null,
      what: "the parent on",
    );
    expect(history().value, isFalse);
  });

  testWidgets("an integration with settings asks for them before it is on", (
    tester,
  ) async {
    app = TestApp.create(integrations: [FakeLocation(), _Account()]);
    await open(tester);
    final pencil = find.byTooltip("Email settings");
    expect(pencil, findsOneWidget);
    expect(find.byTooltip("Location settings"), findsNothing);

    await tester.tap(switchOf("Email"));
    await settleUntil(
      tester,
      () => find.byType(AlertDialog).evaluate().isNotEmpty,
      what: "the form",
    );
    final save = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.text("Save"),
    );
    await tester.enterText(
      find.widgetWithText(TextField, "Email address"),
      "me@example.com",
    );
    await tester.enterText(find.widgetWithText(TextField, "Password"), "wrong");
    await tester.pump();
    await tester.tap(save);
    await settleUntil(
      tester,
      () => find.text("The server refused the password.").evaluate().isNotEmpty,
      what: "the refusal",
    );

    await tester.enterText(find.widgetWithText(TextField, "Password"), "right");
    await tester.pump();
    await tester.tap(save);
    await settleUntil(
      tester,
      () => tester.widget<Switch>(switchOf("Email")).value,
      what: "switched on",
    );
    final file = File(app.config.integrationsFile).readAsStringSync();
    expect(file, contains("me@example.com"));
    expect(file, isNot(contains("right")), reason: "the password is secret");
    expect(app.secrets.integrationSecret("email.password"), "right");
  });

  testWidgets("External Files is switched on once folders are picked, a "
      "lost one drawn as such", (tester) async {
    final files = _Files(
      [
        const PickedFolder(name: "Notes", ref: "a"),
        const PickedFolder(name: "Notes", ref: "b"),
      ],
      lost: {"b"},
    );
    app = TestApp.create(integrations: [FakeLocation(), files]);
    await open(tester);

    await tester.tap(switchOf("External Files"));
    await settleUntil(
      tester,
      () => find.text("Add folder").evaluate().isNotEmpty,
      what: "the form",
    );
    final save = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.text("Save"),
    );
    expect(
      tester
          .widget<FilledButton>(
            find.ancestor(of: save, matching: find.byType(FilledButton)),
          )
          .onPressed,
      isNull,
    );

    for (var i = 0; i < 2; i++) {
      await tester.tap(find.text("Add folder"));
      await tester.pumpAndSettle();
    }
    expect(find.text("Notes"), findsOneWidget);
    final lost = tester.widget<Text>(find.text("Notes (2)"));
    expect(
      lost.style?.color,
      Theme.of(tester.element(find.text("Notes (2)"))).colorScheme.error,
    );

    await tester.tap(find.byTooltip("Remove Notes (2)"));
    await tester.pumpAndSettle();
    expect(find.text("Notes (2)"), findsNothing);

    await tester.tap(save);
    await settleUntil(
      tester,
      () => tester.widget<Switch>(switchOf("External Files")).value,
      what: "switched on",
    );
    expect(
      files.settings.read(ExternalFilesIntegration.folders)?.single.ref,
      "a",
    );
  });
}
