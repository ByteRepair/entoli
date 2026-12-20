import "dart:async";
import "dart:convert";

import "package:http/http.dart" as http;

import "../../../model/log.dart" show logFailure;
import "../../llm/http_stream.dart" show decodeSse;
import "../protocol/mcp_session.dart";

/// What a server said when it refused a request for want of a sign-in: the
/// `WWW-Authenticate` challenge of a 401 or a 403.
class McpChallenge {
  const McpChallenge({
    required this.status,
    this.resourceMetadata,
    this.scope,
    this.error,
  });

  factory McpChallenge.from(http.BaseResponse response) {
    final header = response.headers["www-authenticate"] ?? "";
    String? param(String name) =>
        RegExp('$name="([^"]*)"').firstMatch(header)?.group(1) ??
        RegExp("$name=([^,\\s]+)").firstMatch(header)?.group(1);
    return McpChallenge(
      status: response.statusCode,
      resourceMetadata: param("resource_metadata"),
      scope: param("scope"),
      error: param("error"),
    );
  }

  final int status;

  /// Where the server's protected-resource metadata is, if it says.
  final String? resourceMetadata;

  /// What the request needed, where it asks for more than was granted.
  final String? scope;
  final String? error;

  bool get wantsMoreScope => status == 403 && error == "insufficient_scope";
}

/// What signs a server's requests in. The sign-in itself is the user's; this
/// only carries what it left and renews it where that needs no one.
abstract interface class McpCredentials {
  /// The `Authorization` header's value, or null to send none.
  Future<String?> authorization();

  /// Whether a request [challenge] refused is worth sending again: a token
  /// renewed without the user. Fails with `McpSignInNeeded` where it needs
  /// them.
  Future<bool> recover(McpChallenge challenge);
}

/// MCP over HTTP: each message is a POST, answered with one JSON object or
/// a stream of server-sent events ending in it.
class HttpMcpTransport implements McpTransport {
  HttpMcpTransport(
    this.url, {
    this.headers = const {},
    this.credentials,
    http.Client? client,
  }) : _client = client ?? http.Client();

  final Uri url;

  /// The headers the user set for this server, sent with every request.
  final Map<String, String> headers;
  final McpCredentials? credentials;
  final http.Client _client;

  /// The session the server assigned as it began, sent with every later
  /// request and ended with a `DELETE` on [close].
  String? _sessionId;

  /// Whether the server said it no longer knows [_sessionId].
  var _expired = false;
  String? _protocolVersion;
  var _closed = false;

  /// The requests sent and not answered yet, by id.
  final _unanswered = <Object>{};

  /// How long ending the session waits for a server that may be gone.
  static const _closeTimeout = Duration(seconds: 2);

  @override
  Stream<Json> send(McpOutgoing message) {
    final abort = Completer<void>();
    late final StreamController<Json> out;
    out = StreamController<Json>(
      onListen: () {
        if (message.id case final id?) _unanswered.add(id);
        unawaited(_post(message, abort.future, out));
      },
      onCancel: () {
        if (!abort.isCompleted) abort.complete();
        if (_unanswered.remove(message.id) && message.framing.saysCancelled) {
          _sayCancelled(message);
        }
      },
    );
    return out.stream;
  }

  void _sayCancelled(McpOutgoing message) {
    if (_closed) return;
    send(
      McpOutgoing(
        method: "notifications/cancelled",
        params: {"requestId": message.id},
        framing: message.framing,
      ),
    ).listen(
      null,
      onError: (Object e) =>
          logFailure("mcp", "cancelling a request failed", e),
    );
  }

  Future<void> _post(
    McpOutgoing message,
    Future<void> abort,
    StreamController<Json> out,
  ) async {
    try {
      _protocolVersion = message.framing.version;
      final session = message.framing.keepsSession ? _sessionId : null;
      var response = await _postOnce(message, session, abort);
      if (response.statusCode case 401 || 403) {
        final challenge = McpChallenge.from(response);
        await response.stream.drain<void>();
        try {
          final credentials = this.credentials;
          if (credentials == null) throw const McpSignInNeeded();
          if (!await credentials.recover(challenge)) {
            throw McpSignInNeeded(challenge.error);
          }
        } on McpSignInNeeded catch (e) {
          throw e.pointingTo(challenge.resourceMetadata, challenge.scope);
        }
        response = await _postOnce(message, session, abort);
        if (response.statusCode case 401 || 403) {
          final again = McpChallenge.from(response);
          await response.stream.drain<void>();
          throw McpSignInNeeded(
            again.error,
            again.resourceMetadata,
            again.scope,
          );
        }
      }
      if (response.statusCode == 404 && session != null) {
        await response.stream.drain<void>();
        _expired = true;
        throw const McpSessionExpired();
      }
      if (message.framing.keepsSession) _remember(response);
      await for (final incoming in _read(response)) {
        if (out.isClosed) return;
        if (incoming["id"] == message.id) _unanswered.remove(message.id);
        out.add(incoming);
      }
    } on http.RequestAbortedException {
      return;
    } on McpException catch (e) {
      if (!out.isClosed) out.addError(e);
    } on http.ClientException catch (e) {
      if (!out.isClosed) out.addError(McpConnectionError(e.message));
    } on FormatException {
      if (!out.isClosed) {
        out.addError(
          const McpConnectionError("The server's answer is not JSON."),
        );
      }
    } finally {
      _unanswered.remove(message.id);
      if (!out.isClosed) await out.close();
    }
  }

  Future<http.StreamedResponse> _postOnce(
    McpOutgoing message,
    String? session,
    Future<void> abort,
  ) async {
    final request = http.AbortableRequest("POST", url, abortTrigger: abort)
      ..headers.addAll(headers)
      ..headers.addAll(await _headersOf(message, session))
      ..body = jsonEncode(message.toJson());
    return _client.send(request);
  }

  Future<Map<String, String>> _headersOf(
    McpOutgoing message,
    String? session,
  ) async {
    final authorization = await credentials?.authorization();
    final framing = message.framing;
    return {
      "Content-Type": "application/json",
      "Accept": "application/json, text/event-stream",
      ..._sessionHeaders(
        sessionId: session,
        version: framing.version,
        authorization: authorization,
      ),
      if (framing.mirrorsRequest) ...{
        "Mcp-Method": message.method,
        "Mcp-Name": ?headerValue(message.name),
        for (final MapEntry(:key, :value) in message.paramHeaders.entries)
          "Mcp-Param-$key": headerValue(value)!,
      },
    };
  }

  /// The headers that name the session and its sign-in, shared by requests
  /// and the `DELETE` that ends the session.
  static Map<String, String> _sessionHeaders({
    String? sessionId,
    String? version,
    String? authorization,
  }) => {
    "MCP-Protocol-Version": ?version,
    "Mcp-Session-Id": ?sessionId,
    "Authorization": ?authorization,
  };

  /// The session [response] names, which a server does as it begins one.
  void _remember(http.BaseResponse response) {
    final id = response.headers["mcp-session-id"]?.trim();
    if (id != null && id.isNotEmpty) _sessionId = id;
  }

  /// What [response] carries: nothing for an accepted notification, one
  /// object, or each event of a stream.
  Stream<Json> _read(http.StreamedResponse response) async* {
    final type = response.headers["content-type"] ?? "";
    if (response.statusCode == 202 || response.statusCode == 204) {
      await response.stream.drain<void>();
      return;
    }
    if (response.statusCode >= 400) throw await _refusalIn(response);
    if (type.contains("text/event-stream")) {
      await for (final data in decodeSse(response.stream)) {
        if (data.trim().isEmpty) continue;
        if (jsonDecode(data) case final Map message) yield message.cast();
      }
      return;
    }
    final body = await response.stream.bytesToString();
    if (body.trim().isEmpty) return;
    if (jsonDecode(body) case final Map message) yield message.cast();
  }

  /// Why [response] refused: the JSON-RPC error in its body, whose id is not
  /// looked at, a server that refuses before reading the request having none
  /// to give, or else its status.
  static Future<McpException> _refusalIn(http.StreamedResponse response) async {
    final body = await response.stream.bytesToString();
    try {
      if (jsonDecode(body) case {"error": final Map error}) {
        return McpRpcError.fromJson(error.cast());
      }
    } on FormatException {
      // Not JSON: the status is all it says.
    }
    final reason = response.reasonPhrase;
    return McpConnectionError(
      "The server answered ${response.statusCode}"
      "${reason == null ? "" : " $reason"}.",
      status: response.statusCode,
    );
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    final sessionId = _sessionId;
    final version = _protocolVersion;
    try {
      if (sessionId != null && !_expired) {
        await _end(sessionId, version).timeout(_closeTimeout);
      }
    } on Object catch (e) {
      // Ending a session is the server's to refuse; the client still closes.
      logFailure("mcp", "ending the HTTP session failed", e);
    } finally {
      _client.close();
    }
  }

  Future<void> _end(String sessionId, String? version) async {
    final authorization = await credentials?.authorization();
    await _client.delete(
      url,
      headers: {
        ...headers,
        ..._sessionHeaders(
          sessionId: sessionId,
          version: version,
          authorization: authorization,
        ),
      },
    );
  }
}

/// [value] as a header carries it: as it is where it is plain visible ASCII,
/// base64 of its UTF-8 where it is not, or where it looks encoded already.
String? headerValue(Object? value) {
  if (value == null) return null;
  final text = "$value";
  final plain =
      _visibleAscii.hasMatch(text) &&
      !(text.startsWith("=?base64?") && text.endsWith("?="));
  return plain ? text : "=?base64?${base64.encode(utf8.encode(text))}?=";
}

final _visibleAscii = RegExp(r"^[\x21-\x7E]([\x20-\x7E\t]*[\x21-\x7E])?$");
