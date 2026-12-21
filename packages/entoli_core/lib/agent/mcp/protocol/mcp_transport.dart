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

  /// Whether the handshake begins a session, which a program keeps while it
  /// runs and an HTTP server may name with an `Mcp-Session-Id`. A request in
  /// one that is gone fails with an `McpSessionExpired`.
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
    this.begins = false,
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

  /// Whether this is the handshake, which is sent outside any session.
  final bool begins;

  bool get isRequest => id != null;

  /// What tells the server this request was given up on.
  McpOutgoing get cancellation => McpOutgoing(
    method: "notifications/cancelled",
    params: {"requestId": id},
    framing: framing,
  );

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

  /// Starts the server over where an earlier handshake may have upset it for
  /// the last one, and says whether it did: a program that was asked more than
  /// one, and nothing reached over HTTP.
  Future<bool> restart();

  /// Ends what the transport holds open: a program, its connections.
  Future<void> close();
}
