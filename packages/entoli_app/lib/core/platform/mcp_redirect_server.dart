import "dart:async";
import "dart:io";

import "package:entoli_core/agent/mcp/auth/mcp_sign_in.dart";
import "package:entoli_core/model/log.dart";

/// The loopback listener an MCP sign-in's browser comes back to: the first
/// of the fixed ports that is free, on 127.0.0.1 alone.
class LoopbackMcpRedirectCatcher implements McpRedirectCatcher {
  const LoopbackMcpRedirectCatcher();

  @override
  Future<McpRedirect> open() async {
    for (final port in mcpRedirectPorts) {
      try {
        final server = await HttpServer.bind(
          InternetAddress.loopbackIPv4,
          port,
        );
        return _LoopbackRedirect(server, mcpRedirectUri(port));
      } on SocketException catch (e) {
        logFailure("mcp", "redirect port $port is taken", e.message);
      }
    }
    throw const McpSignInFailed(
      "Every port a sign-in can come back to is taken by another program.",
    );
  }
}

class _LoopbackRedirect implements McpRedirect {
  _LoopbackRedirect(this._server, this.uri) {
    _server.listen(_answer);
  }

  final HttpServer _server;
  final _callback = Completer<Uri>();

  @override
  final Uri uri;

  @override
  Future<Uri> get callback => _callback.future;

  void _answer(HttpRequest request) {
    final ours = request.uri.path == uri.path && !_callback.isCompleted;
    request.response
      ..statusCode = ours ? HttpStatus.ok : HttpStatus.notFound
      ..headers.contentType = ContentType.html
      ..write(ours ? _page : "");
    unawaited(request.response.close());
    if (ours) _callback.complete(uri.replace(query: request.uri.query));
  }

  @override
  Future<void> close() => _server.close(force: true);

  static const _page =
      "<!doctype html><meta charset=utf-8><title>Entoli</title>"
      "<body style='font-family:system-ui;margin:3em'>"
      "<p>Signed in. You can close this window and go back to Entoli.</p>";
}
