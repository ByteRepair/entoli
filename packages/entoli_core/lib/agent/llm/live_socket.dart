import "dart:async";
import "dart:convert";

import "package:web_socket_channel/web_socket_channel.dart";

import "../../model/live_voice.dart";
import "../../model/log.dart";

/// One socket of JSON to a live service, which says once it has taken it.
class LiveSocket {
  LiveSocket(this._channel);

  static const _openWithin = Duration(seconds: 15);

  final WebSocketChannel _channel;
  final _taken = Completer<void>();
  final _messages = StreamController<Map<String, dynamic>>(sync: true);

  /// What the service says once opened, held until listened to. Done once the
  /// socket closed, for [closeReason].
  Stream<Map<String, dynamic>> get messages => _messages.stream;

  /// Why the service closed it, where it said.
  String? get closeReason => switch (_channel.closeReason) {
    final reason? when reason.isNotEmpty => reason,
    _ => null,
  };

  /// Connects, says [hello], and returns once the service answered with the
  /// message [taken] knows.
  Future<void> open({
    Map<String, dynamic>? hello,
    required bool Function(Map<String, dynamic> message) taken,
  }) async {
    try {
      await _channel.ready.timeout(_openWithin);
    } catch (e) {
      logFailure("voice", "the live socket did not open", e.runtimeType);
      throw LiveFailure.notConnected;
    }
    _channel.stream.listen(
      (frame) {
        final message = _decoded(frame);
        if (message == null) return;
        if (_taken.isCompleted) return _messages.add(message);
        if (taken(message)) _taken.complete();
      },
      onError: (Object _) => _dropped(),
      onDone: _dropped,
      cancelOnError: true,
    );
    if (hello != null) send(hello);
    await _taken.future.timeout(
      _openWithin,
      onTimeout: () {
        close();
        throw LiveFailure.notConnected;
      },
    );
  }

  void send(Map<String, dynamic> message) =>
      _channel.sink.add(jsonEncode(message));

  /// Not waited on: the service may never answer the goodbye.
  void close() => unawaited(_channel.sink.close());

  /// The scheme of a socket at [server], which is reached over HTTP.
  static String schemeAt(Uri server) => server.isScheme("http") ? "ws" : "wss";

  /// The service sends its JSON as text or as bytes.
  static Map<String, dynamic>? _decoded(Object? frame) {
    try {
      final json = jsonDecode(
        frame is List<int> ? utf8.decode(frame) : "$frame",
      );
      if (json is Map<String, dynamic>) return json;
    } on FormatException {
      // Falls through to the line below.
    }
    logFailure("voice", "a live message was not JSON");
    return null;
  }

  void _dropped() {
    if (!_taken.isCompleted) {
      _taken.completeError(switch (closeReason) {
        final reason? => StateError(reason),
        null => LiveFailure.notConnected,
      });
    }
    unawaited(_messages.close());
  }
}
