import "package:entoli_core/model/app_data.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/setting.dart";
import "package:entoli_core/model/settings/settings_merge.dart"
    show SyncedProviders;
import "package:entoli_core/model/sync/data_merge.dart";
import "package:flutter_test/flutter_test.dart";

/// The schema's policy is what publication, merging and portability read:
/// what never leaves the device stays out of an offer, a gated key travels
/// only while its switch is on, stamps carry the device that wrote them, and a
/// provider crosses without this machine's program or environment.
void main() {
  test("what is declared unsynced is never published", () {
    final app = SettingsDocument(root: true, tracking: true);
    for (final setting in <Setting<Object>>[
      SettingKeys.deviceName,
      SettingKeys.syncRelayUrl,
      SettingKeys.syncAutoConnect,
      SettingKeys.icloudSync,
      SettingKeys.syncKeepAlive,
      SettingKeys.keepChatsOffline,
      SettingKeys.syncMcpServers,
      SettingKeys.turnUrl,
      SettingKeys.turnUsername,
      SettingKeys.turnRetries,
      SettingKeys.environment,
      SettingKeys.providerAliases,
    ]) {
      expect(setting.sync, isFalse, reason: setting.key);
      expect(setting.publishedBy(app), isFalse, reason: setting.key);
    }
    expect(SettingKeys.totalContext.publishedBy(app), isTrue);
  });

  test("mcpServers travels only while syncMcpServers is on", () {
    SettingsDocument app(bool sync) => SettingsDocument(
      root: true,
      tracking: true,
      json: {"syncMcpServers": sync},
    );
    expect(SettingKeys.mcpServers.publishedBy(app(true)), isTrue);
    expect(SettingKeys.mcpServers.publishedBy(app(false)), isFalse);
    expect(SettingKeys.mcpServersOff.publishedBy(app(true)), isTrue);
    expect(SettingKeys.mcpServersOff.publishedBy(app(false)), isFalse);
  });

  test("stamps keep the device that wrote them, old and new shapes alike", () {
    final old = SettingsDocument(
      root: true,
      tracking: true,
      json: {
        "totalContext": 1000000,
        "modified": {"totalContext": 50},
      },
    );
    expect(old.toJson()["modified"], {
      "totalContext": {"at": 50},
    });

    final by = SettingsDocument(
      root: true,
      tracking: true,
      json: {
        "totalContext": 1000000,
        "modified": {
          "totalContext": {"at": 100, "by": "device-a"},
        },
      },
    );
    expect(by.read(SettingKeys.totalContext), 1000000);
    expect(by.toJson()["modified"], {
      "totalContext": {"at": 100, "by": "device-a"},
    });
    expect(by.copy().toJson(), by.toJson());
  });

  test("a document keeps keys this build does not know", () {
    final document = SettingsDocument(
      root: true,
      tracking: true,
      json: {
        "futureKey": {
          "nested": [1, 2],
        },
      },
    );
    document.set(SettingKeys.totalContext, 1000000);
    expect(document.toJson()["futureKey"], {
      "nested": [1, 2],
    });
  });

  test("a key this build does not know crosses to the other device", () {
    final document = SettingsDocument(root: true, tracking: true)
      ..putRaw("futureKey", {
        "nested": [1, 2],
      }, stamp: const Stamp(at: 10, by: "device-a"));
    final offered = offeredFields(document, app: document);
    expect(offered.keys, contains("futureKey"));
    final replica = SettingsDocument(root: true, tracking: true);
    expect(
      mergeIntoReplica(
        replica,
        offered,
        scope: SettingScope.app,
        localWins: true,
      ),
      isTrue,
    );
    expect(replica.raw["futureKey"], {
      "nested": [1, 2],
    });
    expect(replica.stampOf("futureKey"), const Stamp(at: 10, by: "device-a"));
  });

  test("a key the owner stopped sharing goes from the replica", () {
    final key = SettingKeys.mcpServersOff.key;
    final replica = SettingsDocument(tracking: true)
      ..putRaw(key, ["r1"], stamp: const Stamp(at: 100, by: "device-a"));
    // The owner's offer without the gated key: it shares its servers no more.
    expect(
      mergeIntoReplica(
        replica,
        const {},
        scope: SettingScope.project,
        localWins: false,
      ),
      isTrue,
    );
    expect(replica.has(key), isFalse);
    expect(replica.stampOf(key), isNull);
    // A key the replica never held is nothing to withdraw.
    expect(
      mergeIntoReplica(
        replica,
        const {},
        scope: SettingScope.project,
        localWins: false,
      ),
      isFalse,
    );
  });

  test("the later change wins when two documents meet", () {
    final here = SettingsDocument(
      root: true,
      tracking: true,
      json: {
        "totalContext": 400000,
        "modified": {
          "totalContext": {"at": 100, "by": "device-a"},
        },
      },
    );
    final there = SettingsDocument(
      root: true,
      tracking: true,
      json: {
        "totalContext": 1000000,
        "modified": {
          "totalContext": {"at": 200, "by": "device-b"},
        },
      },
    );
    expect(
      mergeEveryDevice(
        here,
        everyDeviceFields(there, app: here),
        scope: SettingScope.app,
        app: here,
        localWins: true,
      ),
      isTrue,
    );
    expect(here.read(SettingKeys.totalContext), 1000000);
    expect(here.toJson()["modified"], {
      "totalContext": {"at": 200, "by": "device-b"},
    });
  });

  test("a provider crosses without this machine's program and environment", () {
    const mine = LlmProviderConfig(
      api: LlmApi.codexCli,
      baseUrl: "",
      id: "p1",
      name: "Work",
      command: "/usr/local/bin/codex",
      env: {"OPENAI_API_KEY": "secret"},
    );
    final portable = SettingKeys.llmProviders.portable!;
    final encoded = portable.encode([mine]) as Map;
    // One merge item each, the shape the providers exchange in.
    expect(encoded.keys, [SyncedProviders.itemOf("p1")]);
    final json = encoded[SyncedProviders.itemOf("p1")] as Map;
    expect(json["name"], "Work");
    expect(json["api"], "codexCli");
    expect(json.containsKey("id"), isFalse);
    expect(json.containsKey("command"), isFalse);
    expect(json.containsKey("env"), isFalse);

    final read = portable.decode(encoded, here: [mine])!;
    expect(read, hasLength(1));
    expect(read.single.id, "p1");
    expect(read.single.command, "/usr/local/bin/codex");
    expect(read.single.env, {"OPENAI_API_KEY": "secret"});

    final readCold = portable.decode(encoded)!;
    expect(readCold.single.command, isNull);
    expect(readCold.single.env, isEmpty);
  });

  test("the store holds the documents, and a chat's log is none of them", () {
    // A document per settings level, and the store holds those alone.
    for (final scope in SettingScope.values) {
      expect(DataNamespaces.documents, contains(DataNamespaces.of(scope)));
      expect(DataNamespaces.of(scope).scope, scope);
    }
    expect(DataNamespaces.all, containsAll(DataNamespaces.documents));
    expect(DataNamespaces.documents, isNot(contains(DataNamespaces.chatLog)));
    expect(DataNamespaces.chatLog.replication, DataReplication.log);
    // A peer's offer or write may name a document only.
    for (final namespace in DataNamespaces.documents) {
      expect(DataNamespaces.named(namespace.name), same(namespace));
    }
    expect(DataNamespaces.named(DataNamespaces.chatLog.name), isNull);
  });
}
