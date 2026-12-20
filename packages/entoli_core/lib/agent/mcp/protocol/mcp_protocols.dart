import "mcp_2025.dart";
import "mcp_2026.dart";
import "mcp_session.dart";

/// The versions this build speaks, the one it prefers first. Another
/// version is another [McpProtocol] here, and nothing above it changes.
const List<McpProtocol> mcpProtocols = [Mcp2026Protocol(), Mcp2025Protocol()];

/// Tries the protocols this build speaks, in order, until one answers. A
/// version the server refuses is closed and the next tried; any other failure
/// is the connection's own.
class McpNegotiator {
  const McpNegotiator([this.protocols = mcpProtocols]);

  final List<McpProtocol> protocols;

  /// A session over the transport [open] makes fresh for each attempt.
  Future<McpSession> connect(
    McpTransport Function() open,
    McpClientInfo client,
  ) async {
    McpUnsupportedVersion? refused;
    for (final protocol in protocols) {
      final transport = open();
      try {
        return await protocol.connect(transport, client);
      } on McpUnsupportedVersion catch (e) {
        refused = e;
        await _close(transport);
      } on Object {
        await _close(transport);
        rethrow;
      }
    }
    throw refused ?? const McpUnsupportedVersion([]);
  }

  static Future<void> _close(McpTransport transport) async {
    try {
      await transport.close();
    } on Object {
      // The refused attempt has nothing left to give; the refusal stands.
    }
  }
}
