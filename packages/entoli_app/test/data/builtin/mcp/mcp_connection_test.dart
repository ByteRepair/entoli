import "dart:async";

import "package:entoli_core/agent/mcp/mcp_connection.dart";
import "package:entoli_core/agent/mcp/mcp_version_memory.dart";
import "package:entoli_core/agent/mcp/protocol/mcp_session.dart";
import "package:entoli_core/agent/mcp/transport/http_transport.dart";
import "package:entoli_core/model/mcp_server_config.dart";
import "package:flutter_test/flutter_test.dart";
import "package:http/http.dart" show ClientException;

import "fake_mcp_server.dart";

final _config = RemoteMcpServer(
  id: "id-1",
  name: "github",
  url: Uri.parse("https://mcp.example/mcp"),
);

/// A transport that counts how often it was closed.
class _Counted implements McpTransport {
  _Counted(this._inner);

  final McpTransport _inner;
  var closed = 0;

  @override
  Stream<Json> send(McpOutgoing message) => _inner.send(message);

  @override
  Future<bool> restart() => _inner.restart();

  @override
  Future<void> close() async {
    closed++;
    await _inner.close();
  }
}

class _Transports implements McpTransports {
  _Transports(this.server);

  final FakeMcpServer server;
  final opened = <_Counted>[];

  @override
  bool get runsLocal => false;

  @override
  McpTransport transportTo(McpServerConfig config) {
    final transport = _Counted(
      HttpMcpTransport(_config.url, client: server.client),
    );
    opened.add(transport);
    return transport;
  }
}

McpConnection _connection(
  _Transports transports, [
  McpVersionMemory? versions,
  McpServerConfig? config,
]) => McpConnection(
  config ?? _config,
  transports,
  const McpClientInfo(name: "Entoli", version: "1"),
  versions ?? noVersions(),
);

void main() {
  test("a connection that fails to start closes what it opened", () async {
    final transports = _Transports(FakeMcpServer(versions: ["2025-06-18"]));
    final connection = _connection(transports);
    await expectLater(
      connection.session(),
      throwsA(
        isA<McpNoSharedVersion>().having((e) => e.supported, "supported", [
          "2025-06-18",
        ]),
      ),
    );
    expect(transports.opened.single.closed, 1);
    expect(connection.status, isA<McpFailed>());
  });

  test("a legacy server is negotiated without choosing a version", () async {
    final server = FakeMcpServer.legacy();
    final transports = _Transports(server);
    final connection = _connection(transports);

    final session = await connection.session();

    expect(session.discovery.versions, ["2025-06-18"]);
    expect(connection.status, isA<McpConnected>());
    expect(transports.opened.single.closed, 0);
  });

  test(
    "a server found to be older is asked in its version next time",
    () async {
      final server = FakeMcpServer.legacy();
      final versions = noVersions();
      await _connection(_Transports(server), versions).session();
      await _connection(_Transports(server), versions).session();
      expect(server.paramsOf("server/discover"), hasLength(1));
      expect(server.paramsOf("initialize"), hasLength(2));
    },
  );

  test("a server whose version the user picked is asked in it alone", () async {
    final server = FakeMcpServer.legacy();
    final connection = _connection(
      _Transports(server),
      null,
      RemoteMcpServer(
        id: _config.id,
        name: _config.name,
        url: _config.url,
        protocolVersion: "2025-06-18",
      ),
    );
    expect((await connection.session()).version, "2025-06-18");
    expect(server.paramsOf("server/discover"), isEmpty);
  });

  test("a server that left its remembered version is still reached", () async {
    final versions = noVersions();
    await _connection(_Transports(FakeMcpServer.legacy()), versions).session();
    final session = await _connection(
      _Transports(FakeMcpServer()),
      versions,
    ).session();
    expect(session.version, "2026-07-28");
    expect(await versions.versionOf(_config), isNull);
  });

  test("a server that knows no handshake speaks no version", () async {
    final server = FakeMcpServer.legacy()
      ..on("initialize", (_) => const RpcError(-32601, "Method not found"));
    await expectLater(
      _connection(_Transports(server)).session(),
      throwsA(
        isA<McpNoSharedVersion>().having(
          (e) => e.supported,
          "supported",
          isEmpty,
        ),
      ),
    );
  });

  test("a server neither version reaches says what it answered", () async {
    final server = FakeMcpServer.legacy()
      ..on("server/discover", (_) => const RpcError(-32603, "database is down"))
      ..on("initialize", (_) => const RpcError(-32601, "Method not found"));
    await expectLater(
      _connection(_Transports(server)).session(),
      throwsA(
        isA<McpRpcError>().having(
          (e) => e.reason,
          "reason",
          "database is down",
        ),
      ),
    );
  });

  // The Python SDK answers a request it cannot read with the first, and the
  // SDKs' HTTP servers refuse one outside a session with the rest.
  for (final (how, refuse) in <(String, void Function(FakeMcpServer))>[
    (
      "an error of its own",
      (server) => server.on(
        "server/discover",
        (_) => const RpcError(-32602, "Invalid request parameters"),
      ),
    ),
    ("a bare 400", (server) => server.discoverStatus = 400),
    (
      "a 400 whose error names another id",
      (server) => server
        ..discoverStatus = 400
        ..discoverBody =
            '{"jsonrpc":"2.0","id":"server-error",'
            '"error":{"code":-32600,"message":"Missing session ID"}}',
    ),
  ]) {
    test(
      "a legacy server that refuses the probe with $how is reached",
      () async {
        final server = FakeMcpServer.legacy();
        refuse(server);
        final session = await _connection(_Transports(server)).session();
        expect(session.discovery.versions, ["2025-06-18"]);
      },
    );
  }

  for (final status in [429, 503]) {
    test("a server that answers the probe with $status is not taken for a "
        "legacy one", () async {
      final server = FakeMcpServer.legacy()..discoverStatus = status;
      await expectLater(
        _connection(_Transports(server)).session(),
        throwsA(
          isA<McpConnectionError>().having((e) => e.status, "status", status),
        ),
      );
      expect(server.paramsOf("initialize"), isEmpty);
    });
  }

  test("a connection closed while it starts forgets no version", () async {
    final versions = noVersions();
    await _connection(_Transports(FakeMcpServer.legacy()), versions).session();
    final asked = Completer<void>();
    final held = Completer<void>();
    final server = FakeMcpServer.legacy()
      ..on("initialize", (_) async {
        asked.complete();
        await held.future;
        return const RpcError(-32603, "stopped");
      });
    final connection = _connection(_Transports(server), versions);
    final failed = expectLater(connection.session(), throwsA(anything));
    await asked.future;
    unawaited(connection.close());
    held.complete();
    await failed;
    expect(await versions.versionOf(_config), "2025-06-18");
  });

  test("a remembered version that fails is not tried first again", () async {
    final versions = noVersions();
    await _connection(_Transports(FakeMcpServer.legacy()), versions).session();
    final server = FakeMcpServer()
      ..on("initialize", (_) => throw ClientException("reset"));
    final connection = _connection(_Transports(server), versions);

    await expectLater(connection.session(), throwsA(isA<McpConnectionError>()));
    expect((await connection.session()).version, "2026-07-28");
  });

  test(
    "an answer of a shape nothing expected fails as the server's, and is tried again",
    () async {
      final server = FakeMcpServer()
        ..on("tools/list", (_) => {"tools": <Object?>[], "nextCursor": 5});
      final connection = _connection(_Transports(server));
      await expectLater(
        connection.listTools(),
        throwsA(isA<McpConnectionError>()),
      );
      server.on("tools/list", (_) => {"tools": <Object?>[]});
      expect(await connection.listTools(), isEmpty);
    },
  );

  test("a refusal keeps where the server says its sign-in is", () async {
    final server = FakeMcpServer()
      ..requireAuthorization = "Bearer x"
      ..challenge =
          'Bearer resource_metadata="https://auth.example/meta", scope="repo"';
    final connection = _connection(_Transports(server));
    await expectLater(connection.session(), throwsA(isA<McpSignInNeeded>()));
    final status = connection.status as McpNeedsSignIn;
    expect(status.needed.resourceMetadata, "https://auth.example/meta");
    expect(status.needed.scope, "repo");
  });
}
