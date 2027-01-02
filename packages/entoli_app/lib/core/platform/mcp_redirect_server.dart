import "dart:async";
import "dart:io";

import "package:entoli_core/agent/mcp/auth/mcp_sign_in.dart";
import "package:entoli_core/model/log.dart";
import "package:flutter/foundation.dart" show visibleForTesting;

import "loopback_probe.dart";

/// The loopback listener an MCP sign-in's browser comes back to: the first
/// of the fixed ports that is free, on 127.0.0.1 alone.
class LoopbackMcpRedirectCatcher implements McpRedirectCatcher {
  /// [watch] is whether the listener checks it is still there; only iOS
  /// takes a suspended app's listener, so elsewhere it is off unless a test
  /// asks for it.
  const LoopbackMcpRedirectCatcher({this.watch});

  final bool? watch;

  @override
  Future<McpRedirect> open() async {
    for (final port in mcpRedirectPorts) {
      try {
        final server = await HttpServer.bind(
          InternetAddress.loopbackIPv4,
          port,
        );
        return LoopbackMcpRedirect(
          server,
          mcpRedirectUri(port),
          watch: watch ?? Platform.isIOS,
        );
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
  LoopbackMcpRedirect(this._server, this.uri, {required bool watch}) {
    _server.listen(_answer);
    // The sign-in only listens once the browser is open; a failure before
    // then is still its to read, not an uncaught error.
    _callback.future.ignore();
    // A sign-in leaves the app for the browser, and iOS takes a suspended
    // app's listener without telling it (see [loopbackAnswers]). Timers stop
    // while suspended, so this looks as soon as the app is back.
    if (watch) {
      _watch = Timer.periodic(
        const Duration(seconds: 1),
        (_) =>
            _checking ??= _keepListening().whenComplete(() => _checking = null),
      );
    }
  }

  HttpServer _server;
  Timer? _watch;
  Future<void>? _checking;
  final _callback = Completer<Uri>();
  var _closed = false;

  @override
  final Uri uri;

  @override
  Future<Uri> get callback => _callback.future;

  /// Binds [uri]'s port again where nothing answers on it: the redirect the
  /// browser was given names that port, so no other will do.
  Future<void> _keepListening() async {
    if (_closed || await loopbackAnswers(uri.port) || _closed) return;
    logFailure("mcp", "redirect listener on ${uri.port} stopped answering");
    try {
      await _server.close(force: true);
    } catch (e) {
      logFailure("mcp", "could not close the dead redirect listener", e);
    }
    final HttpServer server;
    try {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, uri.port);
    } on SocketException catch (e) {
      logFailure("mcp", "redirect port ${uri.port} taken", e.message);
      _watch?.cancel();
      if (!_closed && !_callback.isCompleted) {
        _callback.completeError(
          const McpSignInFailed(
            "Another program took the port the sign-in comes back to.",
          ),
        );
      }
      return;
    }
    if (_closed) {
      await server.close(force: true);
      return;
    }
    _server = server..listen(_answer);
  }

  void _answer(HttpRequest request) {
    final ours = request.uri.path == uri.path && !_callback.isCompleted;
    request.response
      ..statusCode = ours ? HttpStatus.ok : HttpStatus.notFound
      ..headers.contentType = ContentType.html
      ..write(ours ? _page : "");
    unawaited(request.response.close());
    if (!ours) return;
    _callback.complete(uri.replace(query: request.uri.query));
    _watch?.cancel();
  }

  @override
  Future<void> close() async {
    _closed = true;
    _watch?.cancel();
    // A rebind under way would otherwise leave the port held after this.
    await _checking?.then((_) {}, onError: (_) {});
    await _server.close(force: true);
  }

  /// What iOS does to a suspended app: the listener gone, the server not told.
  @visibleForTesting
  Future<void> dropListener() => _server.close(force: true);

  static const _page =
      "<!doctype html><meta charset=utf-8><title>Entoli</title>"
      "<body style='font-family:system-ui;margin:3em'>"
      "<p>Signed in. You can close this window and go back to Entoli.</p>";
}
