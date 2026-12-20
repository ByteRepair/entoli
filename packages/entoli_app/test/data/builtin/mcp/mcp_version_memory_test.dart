import "package:clock/clock.dart";
import "package:entoli_core/agent/mcp/mcp_version_memory.dart";
import "package:entoli_core/agent/mcp/protocol/mcp_protocols.dart";
import "package:entoli_core/agent/mcp/protocol/mcp_session.dart";
import "package:entoli_core/agent/mcp/transport/http_transport.dart";
import "package:entoli_core/model/mcp_server_config.dart";
import "package:file/memory.dart";
import "package:flutter_test/flutter_test.dart";

import "fake_mcp_server.dart";

const _path = "/mcp_versions.json";
final _found = DateTime(2026, 12);

RemoteMcpServer _config({String url = "https://mcp.example/mcp"}) =>
    RemoteMcpServer(id: "id-1", name: "github", url: Uri.parse(url));

Future<McpAgreement> _agree(FakeMcpServer server) =>
    const McpNegotiator().connect(
      HttpMcpTransport(_config().url, client: server.client),
      const McpClientInfo(name: "Entoli", version: "1"),
    );

void main() {
  late MemoryFileSystem fs;
  setUp(() => fs = MemoryFileSystem());

  /// The memory as a launch of the app reads it.
  McpVersionMemory launch({String appVersion = "1"}) =>
      McpVersionMemory(fs, _path, appVersion: appVersion);

  /// Has [memory] learn what [server] agreed to, [worthRemembering] or not
  /// where the test says.
  Future<void> learn(
    McpVersionMemory memory,
    FakeMcpServer server, {
    bool? worthRemembering,
  }) async {
    final agreed = await _agree(server);
    await memory.learn(_config(), (
      session: agreed.session,
      worthRemembering: worthRemembering ?? agreed.worthRemembering,
    ));
  }

  Future<String?> versionAfter(
    Duration age, {
    String appVersion = "1",
    RemoteMcpServer? config,
  }) => withClock(
    Clock.fixed(_found.add(age)),
    () => launch(appVersion: appVersion).versionOf(config ?? _config()),
  );

  group("a server found to be older", () {
    setUp(
      () => withClock(
        Clock.fixed(_found),
        () => learn(launch(), FakeMcpServer.legacy()),
      ),
    );

    test("is remembered by the next launch", () async {
      expect(await versionAfter(const Duration(days: 6)), "2025-06-18");
    });

    test("is forgotten after a week, however often it was reached", () async {
      await withClock(
        Clock.fixed(_found.add(const Duration(days: 6))),
        () => learn(launch(), FakeMcpServer.legacy()),
      );
      expect(await versionAfter(const Duration(days: 7)), isNull);
    });

    test("is forgotten when the app is updated", () async {
      expect(await versionAfter(Duration.zero, appVersion: "2"), isNull);
    });

    test("is forgotten when it is configured otherwise", () async {
      final moved = _config(url: "https://mcp.example/v2");
      expect(await versionAfter(Duration.zero, config: moved), isNull);
    });

    test("is forgotten when it is updated", () async {
      await withClock(
        Clock.fixed(_found),
        () => learn(launch(), FakeMcpServer.legacy(release: "2")),
      );
      expect(await versionAfter(Duration.zero), isNull);
    });
  });

  test("a server that speaks the preferred version needs no entry", () async {
    await learn(launch(), FakeMcpServer());
    expect(fs.file(_path).existsSync(), isFalse);
  });

  test("a server only silent in a newer version is not remembered", () async {
    await learn(launch(), FakeMcpServer.legacy(), worthRemembering: false);
    expect(await launch().versionOf(_config()), isNull);
  });

  test("a server slow to speak the preferred version is remembered", () async {
    await learn(launch(), FakeMcpServer(), worthRemembering: true);
    expect(await launch().versionOf(_config()), "2026-07-28");
  });

  test("a file that cannot be read is a memory of nothing", () async {
    fs.file(_path).writeAsStringSync("not json");
    expect(await launch().versionOf(_config()), isNull);
  });
}
