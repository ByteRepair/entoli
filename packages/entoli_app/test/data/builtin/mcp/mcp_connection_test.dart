import "package:entoli_core/agent/mcp/mcp_connection.dart";
import "package:entoli_core/agent/mcp/protocol/mcp_session.dart";
import "package:entoli_core/agent/mcp/transport/http_transport.dart";
import "package:entoli_core/model/mcp_server_config.dart";
import "package:flutter_test/flutter_test.dart";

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

McpConnection _connection(_Transports transports) => McpConnection(
  _config,
  transports,
  const McpClientInfo(name: "Entoli", version: "1"),
);

void main() {
  test("a connection that fails to start closes what it opened", () async {
    final transports = _Transports(FakeMcpServer(versions: ["2025-06-18"]));
    final connection = _connection(transports);
    await expectLater(
      connection.session(),
      throwsA(
        isA<McpUnsupportedVersion>().having((e) => e.supported, "supported", [
          "2025-06-18",
        ]),
      ),
    );
    expect(transports.opened, hasLength(2));
    expect(
      transports.opened.every((transport) => transport.closed == 1),
      isTrue,
    );
    expect(connection.status, isA<McpFailed>());
  });

  test("a legacy server is negotiated without choosing a version", () async {
    final server = FakeMcpServer.legacy();
    final transports = _Transports(server);
    final connection = _connection(transports);

    final session = await connection.session();

    expect(session.discovery.versions, ["2025-06-18"]);
    expect(connection.status, isA<McpConnected>());
    expect(transports.opened, hasLength(2));
    expect(transports.opened.first.closed, 1);
    expect(transports.opened.last.closed, 0);
  });

  test(
    "a session the server has ended is started again and the request retried",
    () async {
      final server = FakeMcpServer.legacy()
        ..sessionId = "session-1"
        ..on("tools/list", (_) => {"tools": <Object?>[]});
      final connection = _connection(_Transports(server));

      expect(await connection.listTools(), isEmpty);
      server.sessionExpired = true;
      expect(await connection.listTools(), isEmpty);
      expect(server.paramsOf("initialize"), hasLength(2));
      expect(connection.status, isA<McpConnected>());
    },
  );

  test(
    "a legacy server that refuses the 2026 probe at the HTTP layer is still reached",
    () async {
      final server = FakeMcpServer.legacy()..discoverStatus = 400;
      final transports = _Transports(server);
      final connection = _connection(transports);

      final session = await connection.session();

      expect(session.discovery.versions, ["2025-06-18"]);
      expect(connection.status, isA<McpConnected>());
    },
  );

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
