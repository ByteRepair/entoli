import "mcp_types.dart";

/// How one protocol version frames its messages on the wire: the version it
/// names, and what it asks of a transport beyond carrying the message.
class McpFraming {
  const McpFraming({
    required this.version,
    this.mirrorsRequest = false,
    this.keepsSession = false,
    this.saysCancelled = false,
  });

  /// The protocol version the message speaks, named in `MCP-Protocol-Version`.
  final String version;

  /// Whether a request also carries the 2026 `Mcp-Method`, `Mcp-Name` and
  /// `Mcp-Param-*` headers.
  final bool mirrorsRequest;

  /// Whether the server assigns an `Mcp-Session-Id` on `initialize`, which
  /// later requests carry and `close` ends with a `DELETE`.
  final bool keepsSession;

  /// Whether a request given up on over HTTP is cancelled by a
  /// `notifications/cancelled`, closing its stream not being enough.
  final bool saysCancelled;
}

/// One JSON-RPC message to a server, with what a transport over HTTP mirrors
/// into its headers.
class McpOutgoing {
  const McpOutgoing({
    required this.method,
    required this.params,
    required this.framing,
    this.id,
    this.name,
    this.paramHeaders = const {},
  });

  /// Null for a notification, which nothing answers.
  final Object? id;
  final String method;
  final Json params;

  /// How the protocol version that sends the message frames it.
  final McpFraming framing;

  /// The tool, prompt or resource the request is about: `Mcp-Name`.
  final String? name;

  /// The values a tool asks to have in headers of their own, by header.
  final Map<String, Object> paramHeaders;

  bool get isRequest => id != null;

  Json toJson() => {
    "jsonrpc": "2.0",
    "id": ?id,
    "method": method,
    "params": params,
  };
}

/// How messages reach one server and come back: HTTP, or a local program's
/// standard input and output. Below the protocol, which it knows nothing of
/// beyond what is in [McpOutgoing].
abstract interface class McpTransport {
  /// The messages that come back for [message]: what the server says about
  /// it, then its response, the stream closing after that. A notification
  /// gets an empty stream. Cancelling the subscription cancels the request.
  ///
  /// Fails with an `McpException` where the server cannot be reached or
  /// wants a sign-in.
  Stream<Json> send(McpOutgoing message);

  /// Ends what the transport holds open: a program, its connections.
  Future<void> close();
}
