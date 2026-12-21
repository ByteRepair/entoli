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
  bool get opensAlone => true;

  @override
  McpVerdict verdictOn(McpException failure) => failure.verdict;

  @override
  Future<McpSession> connect(
    McpTransport transport,
    McpClientInfo client, {
    Future<void>? cancel,
  }) => Mcp2025Session._(transport, client).opened(cancel: cancel);
}

class Mcp2025Session extends McpSessionBase {
  Mcp2025Session._(super.transport, super.client);

  @override
  McpFraming get framing => const McpFraming(
    version: _version,
    keepsSession: true,
    saysCancelled: true,
  );

  /// No stream of changes is opened in this version.
  @override
  bool get saysToolsChange => false;

  /// The handshake the session stands on, shared by every request that finds
  /// it lost.
  Future<void>? _begun;

  @override
  Future<void> begin({Future<void>? cancel}) => _begun ??= _initialize(cancel);

  /// [method]'s result, sent again in a new session where the server has
  /// ended this one.
  @override
  Future<Json> request(
    String method,
    Json params, {
    String? name,
    Map<String, Object> paramHeaders = const {},
    McpAsker? asker,
    Future<void>? cancel,
    Duration timeout = McpSessionBase.listTimeout,
  }) async {
    Future<Json> send() => super.request(
      method,
      params,
      name: name,
      paramHeaders: paramHeaders,
      asker: asker,
      cancel: cancel,
      timeout: timeout,
    );
    final begun = begin();
    await begun;
    try {
      return await send();
    } on McpSessionExpired {
      if (identical(_begun, begun)) _begun = null;
      await begin();
      return await send();
    }
  }

  Future<void> _initialize(Future<void>? cancel) async {
    try {
      await _handshake(cancel);
    } on Object {
      _begun = null;
      rethrow;
    }
  }

  Future<void> _handshake(Future<void>? cancel) async {
    final result = await handshake("initialize", {
      "protocolVersion": version,
      "capabilities": <String, Object?>{},
      "clientInfo": clientJson,
    }, cancel: cancel);
    final spoken = jsonAs<String>(result["protocolVersion"]);
    if (spoken != version) {
      throw McpUnsupportedVersion([?spoken]);
    }
    discovered(result, versions: [version], server: result["serverInfo"]);
    await notify("notifications/initialized");
  }
}
