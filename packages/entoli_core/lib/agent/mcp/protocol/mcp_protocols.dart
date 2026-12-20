import "../../../model/log.dart" show logFailure;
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
      } on Object catch (e) {
        await _close(transport);
        if (e is! McpUnsupportedVersion) rethrow;
        // Keep the first refusal that names versions the server speaks; a
        // later attempt with nothing to say leaves that answer standing.
        if (refused == null || refused.supported.isEmpty) refused = e;
      }
    }
    throw refused ?? const McpUnsupportedVersion([]);
  }

  static Future<void> _close(McpTransport transport) async {
    try {
      await transport.close();
    } on Object catch (e) {
      // The refused attempt has nothing left to give; the refusal stands.
      logFailure("mcp", "closing the refused transport failed", e);
    }
  }
}
