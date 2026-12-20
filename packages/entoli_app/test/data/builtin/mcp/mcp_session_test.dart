import "dart:async";
import "dart:convert";

import "package:entoli_core/agent/mcp/protocol/mcp_protocols.dart";
import "package:entoli_core/agent/mcp/protocol/mcp_session.dart";
import "package:entoli_core/agent/mcp/transport/http_transport.dart";
import "package:flutter_test/flutter_test.dart";

import "fake_mcp_server.dart";

const _client = McpClientInfo(name: "Entoli", version: "1.0.0");

Future<McpSession> _connect(
  FakeMcpServer server, {
  McpCredentials? credentials,
}) => mcpProtocols.first.connect(
  HttpMcpTransport(
    Uri.parse("https://mcp.example/mcp"),
    headers: {"X-Team": "core"},
    credentials: credentials,
    client: server.client,
  ),
  _client,
);

Map<String, Object?> _tool(String name, {Map<String, Object?>? properties}) => {
  "name": name,
  "inputSchema": {"type": "object", "properties": properties ?? {}},
};

class _Asker implements McpAsker {
  _Asker(this.answer);

  final McpElicitAnswer answer;
  final asked = <McpElicitation>[];

  @override
  Future<McpElicitAnswer> elicit(McpElicitation request) async {
    asked.add(request);
    return answer;
  }
}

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

class _Credentials implements McpCredentials {
  var token = "old";
  var recovered = 0;

  @override
  Future<String?> authorization() async => "Bearer $token";

  @override
  Future<bool> recover(McpChallenge challenge) async {
    recovered++;
    token = "new";
    return true;
  }
}

void main() {
  test(
    "a server that does not speak 2026-07-28 is refused, saying what it speaks",
    () async {
      final server = FakeMcpServer(versions: ["2025-11-25"]);
      await expectLater(
        _connect(server),
        throwsA(
          isA<McpUnsupportedVersion>().having((e) => e.supported, "supported", [
            "2025-11-25",
          ]),
        ),
      );
    },
  );

  test("a protocol that refuses closes the transport it was handed", () async {
    final server = FakeMcpServer(versions: ["2025-06-18"]);
    final transport = _Counted(
      HttpMcpTransport(
        Uri.parse("https://mcp.example/mcp"),
        client: server.client,
      ),
    );
    await expectLater(
      mcpProtocols.first.connect(transport, _client),
      throwsA(isA<McpUnsupportedVersion>()),
    );
    expect(transport.closed, 1);
  });

  test(
    "a session id the server assigns is not kept by the stateless version",
    () async {
      final server = FakeMcpServer()
        ..sessionId = "session-1"
        ..on("tools/list", (_) => {"tools": <Object?>[]});
      final session = await _connect(server);
      await session.tools();

      expect(
        server.requests.every(
          (request) => request.headers["Mcp-Session-Id"] == null,
        ),
        isTrue,
      );
      await session.close();
      expect(server.deleted, isEmpty);
    },
  );

  test(
    "every request carries the version, the client and the method, in _meta and headers",
    () async {
      final server = FakeMcpServer();
      await _connect(server);
      final request = server.requests.single;
      expect(request.headers["MCP-Protocol-Version"], "2026-07-28");
      expect(request.headers["Mcp-Method"], "server/discover");
      expect(request.headers["Mcp-Session-Id"], isNull);
      expect(request.headers["X-Team"], "core");
      final meta = (jsonDecode(request.body)["params"] as Map)["_meta"] as Map;
      expect(meta["io.modelcontextprotocol/protocolVersion"], "2026-07-28");
      expect(meta["io.modelcontextprotocol/clientInfo"], {
        "name": "Entoli",
        "version": "1.0.0",
      });
    },
  );

  test(
    "a list is read across its pages and kept while the server says it is fresh",
    () async {
      final server = FakeMcpServer()
        ..on(
          "tools/list",
          (params) => params["cursor"] == null
              ? {
                  "tools": [_tool("one")],
                  "nextCursor": "2",
                  "ttlMs": 60000,
                }
              : {
                  "tools": [_tool("two")],
                  "ttlMs": 60000,
                },
        );
      final session = await _connect(server);
      expect((await session.tools()).map((t) => t.name), ["one", "two"]);
      await session.tools();
      expect(server.paramsOf("tools/list"), hasLength(2));
    },
  );

  test("a list with no ttl is read again each time", () async {
    final server = FakeMcpServer()
      ..on(
        "tools/list",
        (_) => {
          "tools": [_tool("one")],
        },
      );
    final session = await _connect(server);
    await session.tools();
    await session.tools();
    expect(server.paramsOf("tools/list"), hasLength(2));
  });

  test(
    "a tool whose x-mcp-header breaks the rules is left out, the rest kept",
    () async {
      final server = FakeMcpServer()
        ..on(
          "tools/list",
          (_) => {
            "tools": [
              _tool(
                "nested",
                properties: {
                  "list": {
                    "type": "array",
                    "items": {"type": "string", "x-mcp-header": "Item"},
                  },
                },
              ),
              _tool(
                "float",
                properties: {
                  "ratio": {"type": "number", "x-mcp-header": "Ratio"},
                },
              ),
              _tool(
                "twice",
                properties: {
                  "a": {"type": "string", "x-mcp-header": "Region"},
                  "b": {"type": "string", "x-mcp-header": "region"},
                },
              ),
              _tool(
                "fine",
                properties: {
                  "region": {"type": "string", "x-mcp-header": "Region"},
                },
              ),
            ],
          },
        );
      final session = await _connect(server);
      expect((await session.tools()).map((t) => t.name), ["fine"]);
    },
  );

  test(
    "a call names its tool and mirrors its header parameters, encoding what is not plain",
    () async {
      final server = FakeMcpServer()
        ..on(
          "tools/list",
          (_) => {
            "tools": [
              _tool(
                "greet",
                properties: {
                  "greeting": {"type": "string", "x-mcp-header": "Greeting"},
                  "count": {"type": "integer", "x-mcp-header": "Count"},
                },
              ),
            ],
          },
        )
        ..on(
          "tools/call",
          (_) => {
            "content": [
              {"type": "text", "text": "hi"},
            ],
          },
        );
      final session = await _connect(server);
      final tool = (await session.tools()).single;
      final result = await session.callTool(tool, {
        "greeting": "Hello, 世界",
        "count": 3,
      });
      expect((result.content.single as McpText).text, "hi");
      final call = server.requests.last;
      expect(call.headers["Mcp-Name"], "greet");
      expect(
        call.headers["Mcp-Param-Greeting"],
        "=?base64?SGVsbG8sIOS4lueVjA==?=",
      );
      expect(call.headers["Mcp-Param-Count"], "3");
    },
  );

  test("a value that only looks encoded is encoded, and padding is kept", () {
    expect(headerValue("plain"), "plain");
    expect(headerValue(" padded "), "=?base64?IHBhZGRlZCA=?=");
    expect(headerValue("=?base64?abc?="), startsWith("=?base64?PT9"));
    expect(headerValue(true), "true");
  });

  test(
    "an answer streamed as events is read past what comes before it",
    () async {
      final server = FakeMcpServer()
        ..on(
          "tools/list",
          (_) => {
            "tools": [_tool("one")],
          },
        );
      final session = await _connect(server);
      server.stream = true;
      expect((await session.tools()).single.name, "one");
    },
  );

  test(
    "a call the server needs input for is asked of the user and sent again with the answer",
    () async {
      final server = FakeMcpServer()
        ..on(
          "tools/call",
          (params) => params["inputResponses"] == null
              ? {
                  "resultType": "input_required",
                  "requestState": "opaque-1",
                  "inputRequests": {
                    "who": {
                      "method": "elicitation/create",
                      "params": {
                        "message": "Which account?",
                        "requestedSchema": {
                          "type": "object",
                          "properties": {
                            "account": {"type": "string"},
                          },
                        },
                      },
                    },
                  },
                }
              : {
                  "content": [
                    {"type": "text", "text": "done"},
                  ],
                },
        );
      final session = await _connect(server);
      final asker = _Asker(const McpAccepted({"account": "work"}));
      final result = await session.callTool(
        McpToolInfo(name: "send", inputSchema: const {}),
        {"to": "x"},
        asker: asker,
      );
      expect((result.content.single as McpText).text, "done");
      expect(asker.asked.single.message, "Which account?");
      final retry = server.paramsOf("tools/call").last;
      expect(retry["arguments"], {"to": "x"});
      expect(retry["requestState"], "opaque-1");
      expect(retry["inputResponses"], {
        "who": {
          "action": "accept",
          "content": {"account": "work"},
        },
      });
    },
  );

  test("a request with nobody to ask declares no elicitation", () async {
    final server = FakeMcpServer()
      ..on("tools/call", (_) => {"content": <Object>[]});
    final session = await _connect(server);
    final tool = McpToolInfo(name: "t", inputSchema: const {});
    await session.callTool(tool, {});
    await session.callTool(tool, {}, asker: _Asker(const McpDeclined()));
    final [alone, asked] = [
      for (final params in server.paramsOf("tools/call"))
        (params["_meta"] as Map)["io.modelcontextprotocol/clientCapabilities"],
    ];
    expect(alone, isEmpty);
    expect((asked as Map).keys, ["elicitation"]);
  });

  test("a server's error comes back as one", () async {
    final server = FakeMcpServer()
      ..on("tools/call", (_) => const RpcError(-32602, "bad arguments"));
    final session = await _connect(server);
    await expectLater(
      session.callTool(McpToolInfo(name: "t", inputSchema: const {}), {}),
      throwsA(isA<McpRpcError>().having((e) => e.code, "code", -32602)),
    );
  });

  test("a refused token is renewed once and the request sent again", () async {
    final server = FakeMcpServer()..requireAuthorization = "Bearer new";
    final credentials = _Credentials();
    await _connect(server, credentials: credentials);
    expect(credentials.recovered, 1);
    expect(server.requests.last.headers["Authorization"], "Bearer new");
  });

  test(
    "a server that wants a sign-in, with nothing to sign in with, says so",
    () async {
      final server = FakeMcpServer()..requireAuthorization = "Bearer x";
      await expectLater(_connect(server), throwsA(isA<McpSignInNeeded>()));
    },
  );

  test("a session the server gave no id has nothing to end", () async {
    final server = FakeMcpServer();
    final session = await _connect(server);
    await session.close();
    expect(server.deleted, isEmpty);
  });

  test("a stopped call stops waiting", () async {
    final answer = Completer<void>();
    addTearDown(answer.complete);
    final server = FakeMcpServer();
    final session = await _connect(server);
    server.on("tools/call", (_) => answer.future);
    final stop = Completer<void>();
    final call = session.callTool(
      McpToolInfo(name: "slow", inputSchema: const {}),
      {},
      cancel: stop.future,
    );
    stop.complete();
    await expectLater(call, throwsA(isA<McpRequestCancelled>()));
  });
}
