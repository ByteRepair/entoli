import "dart:io";

import "package:entoli_core/agent/integrations/device_integrations.dart";
import "package:entoli_core/agent/integrations/integration.dart";
import "package:entoli_core/agent/tools/agent_tool.dart";
import "package:entoli_core/model/app_secrets.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/settings/setting.dart"
    show SettingReach, StringCodec;
import "package:flutter_test/flutter_test.dart";

import "../../fakes.dart";
import "../../harness.dart";

final _kind = IntegrationKind(
  id: "account",
  label: Verbatim("Account"),
  description: Verbatim(""),
);

class _Account extends Integration with NeedsSettings {
  static const server = Setting(
    "server",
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
  IntegrationKind get kind => _kind;

  @override
  List<IntegrationField> get fields => const [
    IntegrationField(server, label: Verbatim("Server")),
    IntegrationField(password, label: Verbatim("Password"), secret: true),
  ];

  @override
  Future<void> checkSettings(SettingsDocument values) async {
    if (values.read(password) == "wrong") throw StateError("refused");
  }

  @override
  List<AgentTool> tools(ToolOffer offer) => const [];
}

SettingsDocument _values(String password) => SettingsDocument(root: true)
  ..set(_Account.server, "mail.example.com")
  ..set(_Account.password, password);

void main() {
  test("an account's settings outlast a restart, its secret apart", () async {
    final config = tempConfig();
    final secrets = AppSecrets(FakeSecretStore());
    final before = _Account();
    final device = DeviceIntegrations(config, [before], secrets: secrets);
    expect((await device.states()).single.access, ConnectorAccess.unset);

    await device.saveSettings(before, _values("hunter2"));

    final after = _Account();
    final restarted = DeviceIntegrations(config, [after], secrets: secrets);
    final state = (await restarted.states()).single;
    expect(state.access, ConnectorAccess.granted);
    expect(after.settings.read(_Account.server), "mail.example.com");
    expect(after.settings.read(_Account.password), "hunter2");
    expect(
      File(config.integrationsFile).readAsStringSync(),
      isNot(contains("hunter2")),
    );
  });

  test("settings the account refuses are not saved", () async {
    final config = tempConfig();
    final account = _Account();
    final device = DeviceIntegrations(config, [
      account,
    ], secrets: AppSecrets(FakeSecretStore()));
    await expectLater(
      device.saveSettings(account, _values("wrong")),
      throwsStateError,
    );
    expect(File(config.integrationsFile).existsSync(), isFalse);
    expect((await device.states()).single.access, ConnectorAccess.unset);
  });
}
