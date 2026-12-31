import "dart:io";

import "package:entoli_app/app/prompts/agent_files.dart";
import "package:entoli_app/app/settings/mcp_servers.dart";
import "package:entoli_app/app/settings/scope.dart";
import "package:entoli_app/app/settings_sync.dart";
import "package:entoli_app/data/sync/node_fields.dart";
import "package:entoli_app/data/sync/settings_ledger.dart";
import "package:entoli_app/data/sync/settings_sync.dart";
import "package:entoli_app/providers.dart" show mcpServersProvider;
import "package:entoli_core/agent/mcp/mcp_connection.dart";
import "package:entoli_core/model/agent_definition.dart";
import "package:entoli_core/model/mcp_server_config.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/prompt_library.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/setting.dart" show Setting;
import "package:entoli_core/store/prompts/skill_import.dart" show agentFilePath;
import "package:entoli_core/transcript/reader.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";

import "../harness.dart";

class _NoLedger implements SettingsLedger {
  @override
  Future<SettingsPairState> read(String peerId) async =>
      SettingsPairState.fromJson(null);

  @override
  Future<void> write(String peerId, SettingsPairState state) async {}

  @override
  Future<void> forget(String peerId) async {}
}

final _remote = RemoteMcpServer(
  id: "r1",
  name: "github",
  url: Uri.parse("https://mcp.example/mcp"),
  headers: const ["X-Api-Key"],
);

const _local = LocalMcpServer(id: "l1", name: "files", command: "mcp-files");

void main() {
  late TestApp app;
  late SettingsSync sync;
  late McpServerLists lists;

  /// The node the driver bound for [setting].
  SyncedNode node(Setting setting) => sync.nodeFields.nodes![setting]!;

  setUp(() async {
    app = TestApp.create();
    sync = SettingsSync(
      selfId: "A",
      ledger: _NoLedger(),
      send: (_, _) async {},
      projectOf: (_) async => null,
      chatProject: (_) async => null,
      inDocumentTurn: (_, _) async => false,
      written: (_, _, _) async {},
    );
    app.container.read(Provider((ref) => SettingsSyncDriver(ref, sync)));
    lists = app.container.read(mcpServerListsProvider);
    await lists.save(
      const AppAddress(),
      _remote,
      secrets: {"X-Api-Key": "sk-1"},
    );
    await lists.save(const AppAddress(), _local);
    await app.secrets.setMcpSecrets({mcpSignInKey("r1"): "token"});
  });

  tearDown(() => app.dispose());

  Future<void> syncOn() => scopeAt(
    ContainerReader(app.container),
    const AppAddress(),
  ).write(SettingKeys.syncMcpServers, true);

  test("nothing of the servers goes while the user has not asked", () {
    expect(
      node(
        SettingKeys.mcpServers,
      ).read().keys.where((k) => k.startsWith("mcp")),
      isEmpty,
    );
  });

  test(
    "a device's replica holds the servers it shares, and none once it stops",
    () async {
      List<McpServerConfig>? replica() => SettingKeys.mcpServers.codec.decode(
        node(SettingKeys.mcpServers).replicaFields(
          node(SettingKeys.mcpServers).read(),
        )[SettingKeys.mcpServers.key],
      );
      expect(replica(), isEmpty);
      await syncOn();
      // The local server and the sign-in are neither's to share.
      expect(replica(), [_remote]);
      await scopeAt(
        ContainerReader(app.container),
        const AppAddress(),
      ).write(SettingKeys.syncMcpServers, false);
      expect(replica(), isEmpty);
      // Sharing stops; the user's own servers stay.
      expect(
        {for (final s in lists.own(const AppAddress())) s.name},
        {"files", "github"},
      );
    },
  );

  test("a remote server goes with its headers; a local one and a sign-in "
      "stay", () async {
    await syncOn();
    final items = node(SettingKeys.mcpServers).read();
    expect(items.keys.where((k) => k.startsWith("mcp")), {"mcp", "mcp:r1"});
    expect(items["mcp:r1"]!["secrets"], {"X-Api-Key": "sk-1"});
    expect("${items["mcp:r1"]}", isNot(contains("token")));
  });

  test("what arrives is taken, beside this device's local servers", () async {
    await syncOn();
    final gitlab = RemoteMcpServer(
      id: "r2",
      name: "gitlab",
      url: Uri.parse("https://gitlab.example/mcp"),
      headers: const ["Token"],
    );
    await node(SettingKeys.mcpServers).write({
      "mcp": const {"on": true},
      "mcp:r2": {
        ...gitlab.toJson(),
        "secrets": {"Token": "t-2"},
      },
    });
    expect(
      [for (final s in lists.own(const AppAddress())) s.name],
      ["files", "gitlab"],
    );
    expect(app.secrets.mcpSecret(gitlab.secretKeyOf("Token")), "t-2");
    expect(app.secrets.mcpSecret(_remote.secretKeyOf("X-Api-Key")), isNull);
  });

  test(
    "a merge with a device that does not sync them changes nothing",
    () async {
      await syncOn();
      await node(SettingKeys.mcpServers).write(const {});
      expect(lists.own(const AppAddress()), hasLength(2));
    },
  );

  test("a server synced under a name a local one holds stays out", () async {
    await syncOn();
    await node(SettingKeys.mcpServers).write({
      "mcp": const {"on": true},
      "mcp:r3": RemoteMcpServer(
        id: "r3",
        name: "files",
        url: Uri.parse("https://files.example/mcp"),
      ).toJson(),
    });
    expect(lists.own(const AppAddress()), [_local]);
  });

  test("a header changed on the other device is taken, and the server "
      "reconnected with it", () async {
    await syncOn();
    final hub = app.container.read(mcpServersProvider);
    final before = hub.connectionTo(_remote);
    await node(SettingKeys.mcpServers).write({
      "mcp": const {"on": true},
      "mcp:r1": {
        ..._remote.toJson(),
        "secrets": {"X-Api-Key": "sk-2"},
      },
    });
    expect(app.secrets.mcpSecret(_remote.secretKeyOf("X-Api-Key")), "sk-2");
    expect(hub.connectionTo(_remote), isNot(same(before)));
  });

  Set<String>? toolsOf(String agent) => AgentDefinition.of(
    PromptDocument.parse(
      CompletionKind.agent,
      agent,
      File(agentFilePath(app.config, agent)).readAsStringSync(),
    ),
  ).tools;

  test("a server that arrives is granted to this device's agents", () async {
    await syncOn();
    await AgentFiles(
      app.config,
    ).write("listed", "---\ntools: read\n---\n\nWork.");
    await node(SettingKeys.mcpServers).write({
      "mcp": const {"on": true},
      "mcp:r1": _remote.toJson(),
      "mcp:r2": RemoteMcpServer(
        id: "r2",
        name: "gitlab",
        url: Uri.parse("https://gitlab.example/mcp"),
      ).toJson(),
    });
    // The one already here is not granted again; the one that arrived is.
    expect(toolsOf("listed"), {"read", "mcp:gitlab"});
  });

  test("a server renamed on the other device carries its grant", () async {
    await syncOn();
    await AgentFiles(
      app.config,
    ).write("listed", "---\ntools: read, mcp:github\n---\n\nWork.");
    await AgentFiles(
      app.config,
    ).write("other", "---\ntools: read\n---\n\nWork.");
    await node(SettingKeys.mcpServers).write({
      "mcp": const {"on": true},
      "mcp:r1": {..._remote.toJson(), "name": "git"},
    });
    expect(toolsOf("listed"), {"read", "mcp:github", "mcp:git"});
    expect(toolsOf("other"), {"read"});
  });

  test("switching MCP sync on grants the servers it syncs", () async {
    await AgentFiles(
      app.config,
    ).write("listed", "---\ntools: read\n---\n\nWork.");
    await syncOn();
    await waitFor(
      () => toolsOf("listed")!.contains("mcp:github"),
      what: "the server to be granted",
    );
    expect(toolsOf("listed"), {"read", "mcp:github"});
  });

  test("a pair sharing the servers anew grants the ones that are on", () async {
    await AgentFiles(
      app.config,
    ).write("listed", "---\ntools: read\n---\n\nWork.");
    // Another kind renewed takes no grant with it.
    await node(SettingKeys.llmProviders).renewed();
    expect(toolsOf("listed"), {"read"});
    await node(SettingKeys.mcpServers).renewed();
    expect(toolsOf("listed"), {"read", "mcp:github"});
  });

  test("a server switched off here is still synced, and not granted", () async {
    await lists.setEnabled(const AppAddress(), _remote, false);
    await AgentFiles(
      app.config,
    ).write("listed", "---\ntools: read\n---\n\nWork.");
    await syncOn();
    await pumpEventQueue();
    expect(node(SettingKeys.mcpServers).read()["mcp:r1"]?["enabled"], isFalse);
    await node(SettingKeys.mcpServers).renewed();
    expect(toolsOf("listed"), {"read"});
  });

  test("a server's status follows the connection opened in place of a "
      "closed one", () async {
    final hub = app.container.read(mcpServersProvider);
    final seen = <McpStatus>[];
    final sub = app.container.listen(
      mcpStatusProvider(_remote),
      (_, next) => seen.addAll([?next.value]),
    );
    addTearDown(sub.close);
    await pumpEventQueue();
    await hub.forget(_remote.id);
    await hub.connectionTo(_remote).session().then((_) {}, onError: (_) {});
    await pumpEventQueue();
    expect(seen.last, isNot(isA<McpIdle>()));
  });
}
