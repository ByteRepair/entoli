import "package:collection/collection.dart";

import "../../../model/log.dart" show logFailure;
import "mcp_2025.dart";
import "mcp_2026.dart";
import "mcp_session.dart";

/// The versions this build speaks, the one it prefers first. Another
/// version is another [McpProtocol] here, and nothing above it changes.
const List<McpProtocol> mcpProtocols = [Mcp2026Protocol(), Mcp2025Protocol()];

/// Finds the version a server speaks: asks in each over the same transport
/// until one is answered, as the specification has a client do.
class McpNegotiator {
  const McpNegotiator([this.protocols = mcpProtocols]);

  final List<McpProtocol> protocols;

  /// A session over [transport], which is closed where no version is agreed
  /// on. [first] is the version to begin with, where the server is known to
  /// have spoken it.
  Future<McpSession> connect(
    McpTransport transport,
    McpClientInfo client, {
    String? first,
  }) async {
    final order = [
      ...protocols.where((protocol) => protocol.version == first),
      ...protocols.where((protocol) => protocol.version != first),
    ];
    final failures = <McpException>[];

    Future<McpSession?> ask(McpProtocol protocol) async {
      try {
        return await protocol.connect(transport, client);
      } on McpException catch (e) {
        if (!e.mayBeOfVersion) rethrow;
        failures.add(e);
        return null;
      }
    }

    try {
      for (final protocol in order) {
        if (await ask(protocol) case final session?) return session;
        // It may have been the version asked before this one that upset it.
        if (!await transport.restart()) continue;
        if (await ask(protocol) case final session?) return session;
      }
      throw _mostTelling(failures);
    } on Object {
      await _close(transport);
      rethrow;
    }
  }

  /// What the server last said of itself, which is of a program started over
  /// where there was one; then the versions it names; or, where it only knew
  /// no handshake, that it speaks no version this build does.
  static McpException _mostTelling(List<McpException> failures) =>
      failures.lastWhereOrNull(
        (e) =>
            e is! McpUnsupportedVersion &&
            !(e is McpRpcError && e.code == McpRpcError.methodNotFound),
      ) ??
      failures.whereType<McpUnsupportedVersion>().firstOrNull ??
      const McpUnsupportedVersion([]);

  static Future<void> _close(McpTransport transport) async {
    try {
      await transport.close();
    } on Object catch (e) {
      logFailure("mcp", "closing a transport nothing was agreed on failed", e);
    }
  }
}
