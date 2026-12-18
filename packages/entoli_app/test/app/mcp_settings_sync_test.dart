import "package:entoli_app/app/settings/mcp_servers.dart";
import "package:entoli_app/app/settings/scope.dart";
import "package:entoli_app/app/settings_sync.dart";
import "package:entoli_app/data/sync/settings_sync.dart";
import "package:entoli_app/providers.dart" show mcpServersProvider;
import "package:entoli_core/agent/mcp/mcp_connection.dart";
import "package:entoli_core/model/mcp_server_config.dart";
import "package:entoli_core/model/settings/keys.dart";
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
  late SettingsSyncDriver driver;
  late McpServerLists lists;

  setUp(() async {
    app = TestApp.create();
    final sync = SettingsSync(
      selfId: "A",
      ledger: _NoLedger(),
      send: (_, _) async {},
    );
    driver = app.container.read(
      Provider((ref) => SettingsSyncDriver(ref, sync)),
    );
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
    expect(driver.read().keys.where((k) => k.startsWith("mcp")), isEmpty);
  });

  test("a remote server goes with its headers; a local one and a sign-in "
      "stay", () async {
    await syncOn();
    final items = driver.read();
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
    await driver.write({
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
      await driver.write(const {});
      expect(lists.own(const AppAddress()), hasLength(2));
    },
  );

  test("a server synced under a name a local one holds stays out", () async {
    await syncOn();
    await driver.write({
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
    await driver.write({
      "mcp": const {"on": true},
      "mcp:r1": {
        ..._remote.toJson(),
        "secrets": {"X-Api-Key": "sk-2"},
      },
    });
    expect(app.secrets.mcpSecret(_remote.secretKeyOf("X-Api-Key")), "sk-2");
    expect(hub.connectionTo(_remote), isNot(same(before)));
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
