import "dart:convert";
import "dart:io";

import "package:entoli_core/model/config.dart";
import "package:entoli_app/data/local/file_secret_store.dart";
import "package:entoli_core/model/app_secrets.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/secret_store.dart";
import "package:entoli_core/model/settings/address.dart";
import "package:entoli_core/model/settings/origin.dart";
import "package:flutter_test/flutter_test.dart";

import "../harness.dart";

/// The secrets the settings pages write, over the store Android gets.
void main() {
  late AppConfig config;

  setUp(() async {
    config = await loadedTempConfig();
  });

  AppSecrets secretsOver() => AppSecrets(FileSecretStore(config));

  test(
    "a stored key is read back, and reads are served from the mirror",
    () async {
      final secrets = secretsOver();

      await secrets.setProviderKey("ollama-cloud", "sk-1");
      expect(secrets.providerKey("ollama-cloud"), "sk-1");

      // A fresh object over the same store reads the same answer.
      final again = secretsOver();
      await again.load();
      expect(again.providerKey("ollama-cloud"), "sk-1");
    },
  );

  test(
    "the file behind it is the store's, and no key lands in settings.json",
    () async {
      final secrets = secretsOver();

      await secrets.setProviderKey("ollama-cloud", "sk-1");
      await settingsIn(config).writeAll(
        AppSettings(llmProviders: const []).doc,
        const SettingAddress.app(SettingsOrigin.here),
      );

      // Through the store, the way a second process would read it.
      final stored = utf8.decode(
        (await FileSecretStore(config).read(providerKeysKey))!,
      );
      expect(stored, contains("sk-1"));
      final settings = File(config.settingsFile).existsSync()
          ? await File(config.settingsFile).readAsString()
          : "";
      expect(settings, isNot(contains("sk-1")));
    },
  );

  test("null clears one entry and leaves the rest", () async {
    final secrets = secretsOver();
    await secrets.setProviderKey("a", "sk-a");
    await secrets.setProviderKey("b", "sk-b");

    await secrets.setProviderKey("a", null);

    expect(secrets.providerKey("a"), isNull);
    expect(secrets.providerKey("b"), "sk-b");

    final again = secretsOver();
    await again.load();
    expect(again.providerKey("a"), isNull);
    expect(again.providerKey("b"), "sk-b");
  });

  test(
    "the last entry removed deletes the item, so nothing is stored at all",
    () async {
      final store = FileSecretStore(config);
      final secrets = AppSecrets(store);
      await secrets.setProviderKey("a", "sk-a");

      await secrets.setProviderKey("a", null);

      // A device with no providers holds nothing: the item is gone, not empty.
      expect(await store.read(providerKeysKey), isNull);
    },
  );

  test("the TURN password rides its own item", () async {
    final store = FileSecretStore(config);
    final secrets = AppSecrets(store);

    await secrets.setTurnPassword("relay-pass");
    expect(secrets.turnPassword, "relay-pass");
    expect(await store.read(turnPasswordKey), utf8.encode("relay-pass"));

    final again = AppSecrets(store);
    await again.load();
    expect(again.turnPassword, "relay-pass");

    await secrets.setTurnPassword(null);
    expect(secrets.turnPassword, isNull);
    expect(await store.read(turnPasswordKey), isNull);
  });
}
