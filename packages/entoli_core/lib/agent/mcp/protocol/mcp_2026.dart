import "dart:async";

import "../../../model/log.dart" show logFailure;
import "mcp_session.dart";
import "mcp_session_base.dart";

const _version = "2026-07-28";

/// MCP 2026-07-28: stateless, every request carrying who is asking and what
/// it can answer in its `_meta`, and a server that wants input mid-request
/// answering with what it needs rather than asking on its own.
class Mcp2026Protocol implements McpProtocol {
  const Mcp2026Protocol();

  @override
  String get version => _version;

  @override
  Future<McpSession> connect(
    McpTransport transport,
    McpClientInfo client,
  ) async {
    final session = Mcp2026Session._(transport, client);
    await session.begin();
    return session;
  }
}

class Mcp2026Session extends McpSessionBase {
  Mcp2026Session._(super.transport, super.client);

  @override
  String get version => _version;

  @override
  Future<void> begin() async {
    final Json result;
    try {
      result = await request("server/discover", {});
    } on McpRpcError catch (e) {
      if (e.code == McpRpcError.methodNotFound) {
        throw const McpUnsupportedVersion([]);
      }
      rethrow;
    }
    final versions = [
      if (result["supportedVersions"] case final List all)
        for (final v in all) "$v",
    ];
    if (!versions.contains(version)) throw McpUnsupportedVersion(versions);
    final meta = jsonObject(result["_meta"]);
    final server = meta["io.modelcontextprotocol/serverInfo"];
    discovered(
      McpDiscovery(
        versions: versions,
        capabilities: McpCapabilities.fromJson(
          jsonObject(result["capabilities"]),
        ),
        server: server is Map
            ? McpServerInfo.fromJson(server.cast<String, Object?>())
            : null,
        instructions: jsonAs<String>(result["instructions"]),
      ),
    );
    if (discovery.capabilities.saysChanges) _listen();
  }

  @override
  bool get namesRequests => true;

  /// [params] as this version sends them: with who is asking and what it
  /// can answer.
  @override
  Json paramsFor(Json params, {required bool asks}) => {
    ...params,
    "_meta": {
      "io.modelcontextprotocol/protocolVersion": version,
      "io.modelcontextprotocol/clientInfo": client.toJson(),
      "io.modelcontextprotocol/clientCapabilities": {
        if (asks)
          "elicitation": {
            "form": <String, Object?>{},
            "url": <String, Object?>{},
          },
      },
    },
  };

  /// Hears which lists change, for as long as the session is open: each says
  /// so and the copy of it is dropped. A stream that ends is opened again,
  /// waiting longer each time it fails.
  void _listen({Duration wait = Duration.zero}) {
    if (closed) return;
    final capabilities = discovery.capabilities;
    final id = nextId();
    listening = transport
        .send(
          McpOutgoing(
            id: id,
            method: "subscriptions/listen",
            params: paramsFor({
              "notifications": {
                if (capabilities.toolsChange) "toolsListChanged": true,
                if (capabilities.promptsChange) "promptsListChanged": true,
                if (capabilities.resourcesChange) "resourcesListChanged": true,
              },
            }, asks: false),
            protocolVersion: version,
            requestHeaders: true,
          ),
        )
        .listen(
          (incoming) {
            final changed = switch (incoming["method"]) {
              "notifications/tools/list_changed" => McpList.tools,
              "notifications/prompts/list_changed" => McpList.prompts,
              "notifications/resources/list_changed" => McpList.resources,
              _ => null,
            };
            if (changed == null) return;
            listChanged(changed);
            wait = Duration.zero;
          },
          onError: (Object error) {
            logFailure("mcp", "listening for changes failed", error);
            _again(wait);
          },
          onDone: () => _again(wait),
          cancelOnError: true,
        );
  }

  void _again(Duration waited) {
    if (closed) return;
    final next = waited == Duration.zero
        ? const Duration(seconds: 2)
        : waited * 2 > const Duration(minutes: 5)
        ? const Duration(minutes: 5)
        : waited * 2;
    Timer(next, () => _listen(wait: next));
  }
}
