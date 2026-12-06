import "dart:io";

import "package:agent_chat/ui/settings/settings_category.dart";
import "package:agent_chat/ui/settings/settings_page.dart";
import "package:entoli_core/agent/integrations/integration.dart";
import "package:entoli_core/agent/integrations/messages/message_history_integration.dart";
import "package:entoli_core/agent/integrations/messages/messages_integration.dart";
import "package:entoli_core/agent/tools/agent_tool.dart";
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
  var _now = IntegrationAccess.notAsked;

  @override
  Future<IntegrationAccess> access() async => _now;

  @override
  Future<IntegrationAccess> requestAccess() async =>
      _now = IntegrationAccess.granted;

  @override
  Future<void> openSystemSettings() async {}

  @override
  List<AgentTool> tools(ToolOffer offer) => const [];
}

void main() {
  late TestApp app;

  tearDown(() => app.dispose());

  Finder locationSwitch() => find.widgetWithText(SwitchListTile, "Location");

  bool isOn(WidgetTester tester) =>
      tester.widget<SwitchListTile>(locationSwitch()).value;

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
    final location = FakeLocation(now: IntegrationAccess.denied);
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
    final location = FakeLocation(now: IntegrationAccess.denied);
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
    Finder row(String label) => find.widgetWithText(SwitchListTile, label);
    await pumpSettings(tester, app, SettingsCategory.integrations);
    await settleUntil(
      tester,
      () => row("Read Message History").evaluate().isNotEmpty,
      what: "the rows",
    );
    SwitchListTile history() =>
        tester.widget<SwitchListTile>(row("Read Message History"));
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
}
