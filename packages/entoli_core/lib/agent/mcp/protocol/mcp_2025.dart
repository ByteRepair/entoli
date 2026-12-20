import "mcp_session.dart";
import "mcp_session_base.dart";

const _version = "2025-06-18";

/// MCP 2025-06-18: the handshake-based revision, where the client and server
/// exchange `initialize` and `notifications/initialized` before any request.
class Mcp2025Protocol implements McpProtocol {
  const Mcp2025Protocol();

  @override
  String get version => _version;

  @override
  Future<McpSession> connect(
    McpTransport transport,
    McpClientInfo client,
  ) async {
    final session = Mcp2025Session._(transport, client);
    await session.begin();
    return session;
  }
}

class Mcp2025Session extends McpSessionBase {
  Mcp2025Session._(super.transport, super.client);

  @override
  String get version => _version;

  @override
  Future<void> begin() async {
    final result = await handshake("initialize", {
      "protocolVersion": version,
      "capabilities": <String, Object?>{},
      "clientInfo": clientJson,
    });
    final spoken = jsonAs<String>(result["protocolVersion"]);
    if (spoken != version) {
      throw McpUnsupportedVersion([?spoken]);
    }
    discoveredFrom(result, versions: [version], server: result["serverInfo"]);
    await notify("notifications/initialized");
  }
}
