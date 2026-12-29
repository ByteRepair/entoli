import "package:entoli_app/app/backup_actions.dart";
import "package:entoli_app/data/backup.dart";
import "package:entoli_app/providers.dart";
import "package:entoli_core/model/app_data.dart";
import "package:entoli_core/model/app_secrets.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/background_work.dart";
import "package:entoli_core/model/chat_repository.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/mcp_server_config.dart" show mcpSignInKey;
import "package:entoli_core/model/settings/address.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_core/model/settings/settings_repo.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;

import "../fakes.dart";
import "../harness.dart";

void main() {
  late FakeBackgroundWork work;
  late FakeBackupHandoff handoff;
  late FakeAppRestart restart;
  List<BackupWork?>? heldAtRestart;
  late ProviderContainer container;
  late AppSecrets secrets;

  setUp(() {
    work = FakeBackgroundWork();
    handoff = FakeBackupHandoff();
    restart = FakeAppRestart()
      ..onRestart = () => heldAtRestart = [...work.backups];
    secrets = AppSecrets(FakeSecretStore());
    final config = tempConfig();
    container = ProviderContainer(
      overrides: [
        appConfigProvider.overrideWithValue(config),
        // A backup writes out what cards were moved first.
        chatRepositoryProvider.overrideWithValue(
          ChatRepository(
            FakeChatStore(),
            FakeBackend(),
            AppData(config),
            appSettings: (_) => AppSettings(),
          ),
        ),
        appSecretsProvider.overrideWithValue(secrets),
        backgroundWorkProvider.overrideWithValue(work),
        backupHandoffProvider.overrideWithValue(handoff),
        appRestartProvider.overrideWithValue(restart),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await handoff.dispose();
  });

  test("writing a backup holds the app until it is written", () async {
    final busy = container.read(backupBusyProvider.notifier);
    await busy.run(busy.export);
    expect(work.backups, [BackupWork.writing, null]);
  });

  test("a restore holds the app across its restart", () async {
    final busy = container.read(backupBusyProvider.notifier);
    await busy.run(busy.export);
    work.backups.clear();

    final backup = await openBackup(handoff.saved.single.path);
    await busy.run(() => busy.restore(backup));

    expect(heldAtRestart, [BackupWork.restoring]);
    expect(work.backups, [BackupWork.restoring, null]);
  });

  test(
    "carries the provider keys only where asked, and restores them",
    () async {
      final config = container.read(appConfigProvider);
      final settings = SettingsRepo(AppData(config));
      const at = SettingAddress.app(SettingsOrigin.here);
      await settings.write(SettingKeys.llmProviders, const [
        LlmProviderConfig(
          id: "openai",
          api: LlmApi.openai,
          baseUrl: "https://api.openai.com/v1",
        ),
      ], at);
      await secrets.setProviderKey("openai", "sk-1");
      final busy = container.read(backupBusyProvider.notifier);
      await busy.run(busy.export);
      expect((await openBackup(handoff.saved.last.path)).providerKeys, isEmpty);

      await settings.write(SettingKeys.backupProviderKeys, true, at);
      await busy.run(busy.export);
      final backup = await openBackup(handoff.saved.last.path);
      expect(backup.providerKeys, {"openai": "sk-1"});

      await secrets.setProviderKey("openai", null);
      await busy.run(() => busy.restore(backup));
      expect(secrets.providerKey("openai"), "sk-1");
    },
  );

  test(
    "carries the MCP servers' secrets only where asked, never a sign-in",
    () async {
      final config = container.read(appConfigProvider);
      await secrets.setMcpSecrets({
        "s1.header.X-Api-Key": "sk-2",
        mcpSignInKey("s1"): "{\"access\":\"t\"}",
      });
      final busy = container.read(backupBusyProvider.notifier);
      await busy.run(busy.export);
      expect((await openBackup(handoff.saved.last.path)).mcpSecrets, isEmpty);

      await SettingsRepo(AppData(config)).write(
        SettingKeys.backupMcpSecrets,
        true,
        SettingAddress.app(SettingsOrigin.here),
      );
      await busy.run(busy.export);
      final backup = await openBackup(handoff.saved.last.path);
      expect(backup.mcpSecrets, {"s1.header.X-Api-Key": "sk-2"});

      await secrets.setMcpSecrets({"s1.header.X-Api-Key": null});
      await busy.run(() => busy.restore(backup));
      expect(secrets.mcpSecret("s1.header.X-Api-Key"), "sk-2");
    },
  );

  test("carries no replica of a paired device", () async {
    final config = container.read(appConfigProvider);
    final data = AppData(config, deviceId: "here");
    const peer = SettingsOrigin.device("peer");
    data
        .document(peer, DataNamespaces.projectSettings, project: "work")
        .set(SettingKeys.turnMaxSteps, 20);
    await data.persist(peer, DataNamespaces.projectSettings, project: "work");
    expect(
      config.fs
          .file(p.join(config.syncDir, "peer", "projectSettings", "work.json"))
          .existsSync(),
      isTrue,
    );

    final busy = container.read(backupBusyProvider.notifier);
    await busy.run(busy.export);
    final backup = await openBackup(handoff.saved.last.path);
    expect(
      backup.members.where((member) => member.startsWith("sync/")),
      isEmpty,
    );
  });
}
