import "dart:async";
import "dart:io";

import "package:entoli_core/agent/mcp/auth/mcp_sign_in.dart";
import "package:entoli_core/model/log.dart";
import "package:flutter/foundation.dart" show visibleForTesting;

import "loopback_probe.dart";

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
        return LoopbackMcpRedirect(server, mcpRedirectUri(port));
      } on SocketException catch (e) {
        logFailure("mcp", "redirect port $port is taken", e.message);
      }
    }
    throw const McpSignInFailed(
      "Every port a sign-in can come back to is taken by another program.",
    );
  }
}

@visibleForTesting
class LoopbackMcpRedirect implements McpRedirect {
  LoopbackMcpRedirect(this._server, this.uri) {
    _server.listen(_answer);
    // A sign-in leaves the app for the browser, and a phone's system closes a
    // suspended app's listener without telling it (see [loopbackAnswers]).
    // Timers stop while suspended, so this looks as soon as the app is back.
    _watch = Timer.periodic(
      const Duration(seconds: 1),
      (_) => unawaited(_keepListening()),
    );
  }

  HttpServer _server;
  late final Timer _watch;
  final _callback = Completer<Uri>();
  var _checking = false;
  var _closed = false;

  @override
  final Uri uri;

  @override
  Future<Uri> get callback => _callback.future;

  /// Binds [uri]'s port again where nothing answers on it: the redirect the
  /// browser was given names that port, so no other will do.
  Future<void> _keepListening() async {
    if (_checking || _closed) return;
    _checking = true;
    try {
      if (await loopbackAnswers(uri.port) || _closed) return;
      logFailure("mcp", "redirect listener on ${uri.port} stopped answering");
      try {
        await _server.close(force: true);
      } catch (e) {
        logFailure("mcp", "could not close the dead redirect listener", e);
      }
      try {
        _server = await HttpServer.bind(InternetAddress.loopbackIPv4, uri.port);
      } on SocketException catch (e) {
        logFailure("mcp", "redirect port ${uri.port} taken", e.message);
        _watch.cancel();
        if (!_callback.isCompleted) {
          _callback.completeError(
            const McpSignInFailed(
              "Another program took the port the sign-in comes back to.",
            ),
          );
        }
        return;
      }
      if (_closed) return unawaited(_server.close(force: true));
      _server.listen(_answer);
    } finally {
      _checking = false;
    }
  }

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
  Future<void> close() {
    _closed = true;
    _watch.cancel();
    return _server.close(force: true);
  }

  /// What iOS does to a suspended app: the listener gone, the server not told.
  @visibleForTesting
  Future<void> dropListener() => _server.close(force: true);

  static const _page =
      "<!doctype html><meta charset=utf-8><title>Entoli</title>"
      "<body style='font-family:system-ui;margin:3em'>"
      "<p>Signed in. You can close this window and go back to Entoli.</p>";
}
