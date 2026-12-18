import "dart:async";
import "dart:convert";

import "package:http/http.dart" as http;
import "package:http/testing.dart";

/// An MCP 2026-07-28 server over a `MockClient`: each method answered by a
/// handler of the test's, every request it got kept with its headers.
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

  final _handlers =
      <String, FutureOr<Object?> Function(Map<String, Object?> params)>{};

  /// Every request, in order.
  final requests = <http.Request>[];

  /// Streams the next answer as server-sent events rather than one object.
  var stream = false;

  /// Refuses requests whose `Authorization` is not this, with a 401.
  String? requireAuthorization;

  /// What a refusal's `WWW-Authenticate` says.
  var challenge = 'Bearer error="invalid_token"';

  /// [method]'s result, or a future of it to hold the answer; a handler
  /// answering an [RpcError] sends it as the JSON-RPC error.
  void on(
    String method,
    Object? Function(Map<String, Object?> params) answer,
  ) => _handlers[method] = answer;

  Iterable<Map<String, Object?>> paramsOf(String method) => [
    for (final request in requests)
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
    final message = jsonDecode(request.body) as Map<String, Object?>;
    if (message["id"] == null) return http.Response("", 202);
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
    if (stream) {
      return http.Response(
        'data: {"jsonrpc":"2.0","method":"notifications/progress","params":{}}\n\n'
        "data: $body\n\n",
        200,
        headers: {"content-type": "text/event-stream"},
      );
    }
    return http.Response(
      body,
      200,
      headers: {"content-type": "application/json"},
    );
  });
}

class RpcError {
  const RpcError(this.code, this.message);

  final int code;
  final String message;
}
