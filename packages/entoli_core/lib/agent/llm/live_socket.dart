import "dart:async";
import "dart:convert";
import "dart:typed_data";

import "package:web_socket_channel/web_socket_channel.dart";

import "../../model/formatting.dart" show nonBlank;
import "../../model/l10n/translation.dart";
import "../../model/live_voice.dart";
import "../../model/log.dart";
import "live_message.dart";

/// One socket of JSON to a live service, which says once it has taken it and
/// is then sent the microphone's samples.
abstract class LiveSocket {
  LiveSocket(this._channel);

  static const _openWithin = Duration(seconds: 15);

  final WebSocketChannel _channel;
  final _taken = Completer<void>();
  final _messages = StreamController<Map<String, dynamic>>(sync: true);

  /// What the service says once opened, held until listened to. Done once the
  /// socket closed, for [closeReason].
  Stream<Map<String, dynamic>> get messages => _messages.stream;

  /// Why the service closed it, where it said.
  String? get closeReason => nonBlank(_channel.closeReason ?? "");

  /// The channel being [dialled], or why there is none in words for the user.
  static Future<WebSocketChannel> connected(
    Future<WebSocketChannel> dialled,
  ) async {
    try {
      return await dialled;
    } catch (e) {
      // Its kind alone, since the address it may quote holds the key.
      logFailure("voice", "the live socket did not open", e.runtimeType);
      throw LiveFailure.notConnected;
    }
  }

  /// Says [hello], and returns once the service answered with the
  /// message [taken] knows.
  Future<void> open({
    Map<String, dynamic>? hello,
    required bool Function(Map<String, dynamic> message) taken,
  }) async {
    _channel.stream.listen(
      (frame) {
        final message = liveMessage(frame);
        if (message == null) return;
        if (_taken.isCompleted) return _messages.add(message);
        if (taken(message)) _taken.complete();
      },
      onError: (Object e) {
        // Its kind alone, since the address it may quote holds the key.
        logFailure("voice", "the live socket failed", e.runtimeType);
        _dropped();
      },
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

  /// Sends [samples] of the microphone, at [LiveAudio.heardRate].
  void hear(Uint8List samples);

  /// Says the microphone shut, so what was heard is taken as finished without
  /// waiting for a silence that is not coming.
  void endAudio();

  /// Whether it can be spoken into again after [endAudio].
  bool get reusable;

  void send(Map<String, dynamic> message) =>
      _channel.sink.add(jsonEncode(message));

  /// Not waited on: the service may never answer the goodbye.
  void close() => unawaited(_channel.sink.close());

  /// The scheme of a socket at [server], which is reached over HTTP.
  static String schemeAt(Uri server) => server.isScheme("http") ? "ws" : "wss";

  void _dropped() {
    if (!_taken.isCompleted) {
      _taken.completeError(switch (closeReason) {
        final reason? => LiveFailure(Verbatim(reason)),
        null => LiveFailure.notConnected,
      });
    }
    unawaited(_messages.close());
  }
}
