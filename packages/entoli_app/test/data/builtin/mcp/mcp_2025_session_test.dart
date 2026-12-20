import "dart:convert";

import "package:entoli_core/agent/mcp/protocol/mcp_protocols.dart";
import "package:entoli_core/agent/mcp/protocol/mcp_session.dart";
import "package:entoli_core/agent/mcp/transport/http_transport.dart";
import "package:flutter_test/flutter_test.dart";

import "fake_mcp_server.dart";

const _client = McpClientInfo(name: "Entoli", version: "1.0.0");

McpProtocol get _old =>
    mcpProtocols.firstWhere((protocol) => protocol.version == "2025-06-18");

Future<McpSession> _connect(FakeMcpServer server) => _old.connect(
  HttpMcpTransport(Uri.parse("https://mcp.example/mcp"), client: server.client),
  _client,
);

FakeMcpServer _legacy({
  Map<String, Object?> capabilities = const {"tools": {}},
}) => FakeMcpServer()
  ..on("server/discover", (_) => const RpcError(-32601, "Method not found"))
  ..on(
    "initialize",
    (_) => {
      "protocolVersion": "2025-06-18",
      "capabilities": capabilities,
      "serverInfo": {"name": "old", "version": "1"},
      "instructions": "read me",
    },
  );

Map<String, Object?> _tool(String name) => {
  "name": name,
  "inputSchema": {"type": "object", "properties": <String, Object?>{}},
};

void main() {
  test(
    "the handshake sends initialize, checks the version and sends initialized",
    () async {
      final server = _legacy(
        capabilities: {
          "tools": {"listChanged": true},
          "resources": {},
        },
      );
      final session = await _connect(server);

      expect(server.paramsOf("initialize").single, {
        "protocolVersion": "2025-06-18",
        "capabilities": <String, Object?>{},
        "clientInfo": {"name": "Entoli", "version": "1.0.0"},
      });
      expect(server.paramsOf("notifications/initialized"), hasLength(1));
      expect(
        server.requests.first.headers["MCP-Protocol-Version"],
        "2025-06-18",
      );
      expect(session.discovery.versions, ["2025-06-18"]);
      expect(session.discovery.capabilities.tools, isTrue);
      expect(session.discovery.capabilities.toolsChange, isTrue);
      expect(session.discovery.capabilities.resources, isTrue);
      expect(session.discovery.server!.name, "old");
      expect(session.discovery.instructions, "read me");
    },
  );

  test("its requests carry no 2026 metadata or request headers", () async {
    final server = _legacy()
      ..on(
        "tools/list",
        (_) => {
          "tools": [_tool("one")],
        },
      );
    final session = await _connect(server);
    await session.tools();

    final request = server.requests.last;
    expect(jsonDecode(request.body)["params"], isEmpty);
    expect(request.headers["Mcp-Name"], isNull);
    expect(request.headers["Mcp-Method"], isNull);
  });

  test("a list is read across its pages and read fresh each time", () async {
    final server = _legacy()
      ..on(
        "tools/list",
        (params) => params["cursor"] == null
            ? {
                "tools": [_tool("one")],
                "nextCursor": "2",
              }
            : {
                "tools": [_tool("two")],
              },
      );
    final session = await _connect(server);

    expect((await session.tools()).map((tool) => tool.name), ["one", "two"]);
    await session.tools();
    expect(server.paramsOf("tools/list"), hasLength(4));
  });

  test("a tool call, prompt and resource read use the shared shapes", () async {
    final server = _legacy()
      ..on(
        "tools/call",
        (_) => {
          "content": [
            {"type": "text", "text": "hi"},
          ],
        },
      )
      ..on(
        "prompts/get",
        (_) => {
          "messages": [
            {
              "role": "user",
              "content": {"type": "text", "text": "hello"},
            },
          ],
        },
      )
      ..on(
        "resources/read",
        (_) => {
          "contents": [
            {"uri": "file:///a", "text": "body"},
          ],
        },
      );
    final session = await _connect(server);

    final tool = await session.callTool(
      const McpToolInfo(name: "greet", inputSchema: {}),
      {"who": "Ada"},
    );
    expect((tool.content.single as McpText).text, "hi");
    expect(server.paramsOf("tools/call").single, {
      "name": "greet",
      "arguments": {"who": "Ada"},
    });

    final prompt = await session.prompt("welcome", {"name": "Ada"});
    expect(prompt.asText, "hello");
    expect(server.paramsOf("prompts/get").single, {
      "name": "welcome",
      "arguments": {"name": "Ada"},
    });

    final contents = await session.read("file:///a");
    expect(contents.single.asText, "body");
    expect(server.paramsOf("resources/read").single, {"uri": "file:///a"});
  });

  test(
    "an answer of another protocol version is refused with that version",
    () async {
      final server = FakeMcpServer()
        ..on(
          "server/discover",
          (_) => const RpcError(-32601, "Method not found"),
        )
        ..on(
          "initialize",
          (_) => {
            "protocolVersion": "2024-11-05",
            "capabilities": <String, Object?>{},
            "serverInfo": {"name": "older", "version": "1"},
          },
        );
      await expectLater(
        _connect(server),
        throwsA(
          isA<McpUnsupportedVersion>().having((e) => e.supported, "supported", [
            "2024-11-05",
          ]),
        ),
      );
    },
  );

  test("a server that does not answer initialize speaks no version", () async {
    final server = FakeMcpServer()
      ..on(
        "server/discover",
        (_) => const RpcError(-32601, "Method not found"),
      );
    await expectLater(
      _connect(server),
      throwsA(
        isA<McpUnsupportedVersion>().having(
          (e) => e.supported,
          "supported",
          [],
        ),
      ),
    );
  });

  test(
    "the session id the server assigns is carried on later requests and ended with DELETE",
    () async {
      final server = FakeMcpServer.legacy()
        ..sessionId = "session-1"
        ..on("tools/list", (_) => {"tools": <Object?>[]});
      final session = await _connect(server);
      await session.tools();

      expect(server.requests.first.headers["Mcp-Session-Id"], isNull);
      final later = server.requests.last;
      expect(later.headers["Mcp-Session-Id"], "session-1");
      expect(later.headers["MCP-Protocol-Version"], "2025-06-18");

      await session.close();
      final delete = server.deleted.single;
      expect(delete.headers["Mcp-Session-Id"], "session-1");
      expect(delete.headers["MCP-Protocol-Version"], "2025-06-18");
    },
  );
}
