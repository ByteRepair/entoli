import "mcp_2025.dart";
import "mcp_2026.dart";
import "mcp_session.dart";

/// The versions this build speaks, the one it prefers first. Another
/// version is another [McpProtocol] here, and nothing above it changes.
const List<McpProtocol> mcpProtocols = [Mcp2026Protocol(), Mcp2025Protocol()];

/// Tries the protocols this build speaks, in order, until one answers. Each
/// protocol closes the transport it refuses, so the next is tried on a fresh
/// one; any other failure is the connection's own.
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
      try {
        return await protocol.connect(open(), client);
      } on McpUnsupportedVersion catch (e) {
        // The preferred version's refusal says most, unless only a later one
        // names the versions the server speaks.
        if (refused == null ||
            (refused.supported.isEmpty && e.supported.isNotEmpty)) {
          refused = e;
        }
      }
    }
    throw refused ?? const McpUnsupportedVersion([]);
  }
}
