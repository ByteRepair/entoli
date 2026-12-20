import "dart:async";
import "dart:convert";

import "package:entoli_core/agent/mcp/mcp_version_memory.dart";
import "package:file/memory.dart";
import "package:http/http.dart" as http;
import "package:http/testing.dart";

/// A memory of the servers' versions that starts empty.
McpVersionMemory noVersions() =>
    McpVersionMemory(MemoryFileSystem(), "/mcp_versions.json", appVersion: "1");

/// An MCP server over a `MockClient`: each method answered by a handler of
/// the test's, every request it got kept with its headers. It speaks
/// 2026-07-28 by default; [FakeMcpServer.legacy] speaks 2025-06-18.
class FakeMcpServer {
  FakeMcpServer({
    Map<String, Object?> capabilities = const {"tools": {}},
    List<String> versions = const ["2026-07-28"],
  }) {
    on(
      "server/discover",
      (_) => {
        "supportedVersions": versions,
        "capabilities": capabilities,
        "_meta": {
          "io.modelcontextprotocol/serverInfo": {
            "name": "fake",
            "version": "1",
          },
        },
      },
    );
  }

  /// A server that refuses `server/discover` and answers `initialize` with
  /// the 2025-06-18 handshake.
  factory FakeMcpServer.legacy({
    Map<String, Object?> capabilities = const {"tools": {}},
    String protocolVersion = "2025-06-18",
    String serverName = "legacy",
    String release = "1",
    String? instructions,
  }) {
    final server = FakeMcpServer(capabilities: capabilities);
    server
      ..on("server/discover", (_) => const RpcError(-32601, "Method not found"))
      ..on(
        "initialize",
        (_) => {
          "protocolVersion": protocolVersion,
          "capabilities": capabilities,
          "serverInfo": {"name": serverName, "version": release},
          "instructions": ?instructions,
        },
      );
    return server;
  }

  final _handlers =
      <String, FutureOr<Object?> Function(Map<String, Object?> params)>{};

  /// Every request, in order.
  final requests = <http.Request>[];

  /// The `DELETE`s the client sent to end a session.
  final deleted = <http.Request>[];

  /// Streams the next answer as server-sent events rather than one object.
  var stream = false;

  /// Refuses requests whose `Authorization` is not this, with a 401.
  String? requireAuthorization;

  /// What a refusal's `WWW-Authenticate` says.
  var challenge = 'Bearer error="invalid_token"';

  /// The session id the server assigns in its response headers, where one is
  /// to be used.
  String? sessionId;

  /// The HTTP status to refuse `server/discover` with, as a server that
  /// checks the headers before the method does, and the body it says why in.
  int? discoverStatus;
  var discoverBody = "";

  /// The HTTP status an accepted notification is answered with.
  var notificationStatus = 202;

  final _forgotten = <String>{};

  /// Forgets the session [id], a request on it answered 404, and assigns
  /// [next] from then on.
  void expire(String id, {required String next}) {
    _forgotten.add(id);
    sessionId = next;
  }

  /// [method]'s result, or a future of it to hold the answer; a handler
  /// answering an [RpcError] sends it as the JSON-RPC error.
  void on(
    String method,
    Object? Function(Map<String, Object?> params) answer,
  ) => _handlers[method] = answer;

  Iterable<Map<String, Object?>> paramsOf(String method) => [
    for (final request in requests)
      if (request.method == "POST")
        if (jsonDecode(request.body) case {
          "method": final m,
          "params": final Map p,
        } when m == method)
          p.cast(),
  ];

  late final client = MockClient((request) async {
    requests.add(request);
    if (requireAuthorization case final wanted?
        when request.headers["Authorization"] != wanted) {
      return http.Response("", 401, headers: {"www-authenticate": challenge});
    }
    if (request.method == "DELETE") {
      deleted.add(request);
      return http.Response("", 204);
    }
    final message = jsonDecode(request.body) as Map<String, Object?>;
    if (_forgotten.contains(request.headers["Mcp-Session-Id"])) {
      return http.Response("", 404);
    }
    if (message["id"] == null) return http.Response("", notificationStatus);
    if (message["method"] == "server/discover" && discoverStatus != null) {
      return http.Response(
        discoverBody,
        discoverStatus!,
        headers: {"content-type": "application/json"},
      );
    }
    final handler = _handlers[message["method"]];
    final answer = handler == null
        ? {
            "error": {"code": -32601, "message": "Method not found"},
          }
        : switch (await handler((message["params"] as Map).cast())) {
            final RpcError e => {
              "error": {"code": e.code, "message": e.message},
            },
            final result => {"result": result},
          };
    final body = jsonEncode({"jsonrpc": "2.0", "id": message["id"], ...answer});
    final headers = {"mcp-session-id": ?sessionId};
    if (stream) {
      return http.Response(
        'data: {"jsonrpc":"2.0","method":"notifications/progress","params":{}}\n\n'
        "data: $body\n\n",
        200,
        headers: {"content-type": "text/event-stream", ...headers},
      );
    }
    return http.Response(
      body,
      200,
      headers: {"content-type": "application/json", ...headers},
    );
  });
}

class RpcError {
  const RpcError(this.code, this.message);

  final int code;
  final String message;
}
