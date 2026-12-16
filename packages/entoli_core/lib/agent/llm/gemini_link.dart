import "dart:async";
import "dart:typed_data";

import "package:web_socket_channel/web_socket_channel.dart";

import "../../model/live_voice.dart";
import "../../model/voice.dart";
import "gemini_live_socket.dart";

/// The connection of a Gemini Live conversation: one after another, the
/// sockets it is held over. The service ends each after some minutes, and the
/// next takes the conversation up where the last left it, which nothing above
/// this is told.
class GeminiLink {
  GeminiLink(
    this._endpoint, {
    required this._setup,
    required this._onMessage,
    required this._onEnded,
    this._dial = WebSocketChannel.connect,
  });

  final Uri _endpoint;
  final Dial _dial;

  /// What a socket is opened with, before the handle it resumes under.
  final Map<String, dynamic> _setup;

  final void Function(Map<String, dynamic> message) _onMessage;

  /// The conversation is over, and not by [close].
  final void Function(String why) _onEnded;

  GeminiLiveSocket? _socket;

  /// What the next socket resumes under. Spent by the socket it opens, so one
  /// that will not open is not tried twice.
  String? _resumeWith;

  /// The next socket is being opened, the conversation still on the last:
  /// that one closing meanwhile ends nothing.
  var _resuming = false;
  var _closed = false;

  /// Opens a socket and sets the conversation up on it, returning once the
  /// service has taken that.
  Future<void> connect() async {
    final setup = {
      ..._setup,
      "sessionResumption": {"handle": ?_resumeWith},
    };
    _resumeWith = null;
    final socket = await GeminiLiveSocket.connect(
      _endpoint,
      setup: setup,
      dial: _dial,
    );
    // Closed while it connected: nothing else would close this one.
    if (_closed) {
      socket.close();
      throw LiveFailure.over;
    }
    final last = _socket;
    _socket = socket;
    last?.close();
    socket.messages.listen((message) {
      if (socket == _socket) _read(message);
    }, onDone: () => _dropped(socket));
  }

  void hear(Uint8List samples) => _open?.hear(samples);
  void endAudio() => _open?.endAudio();
  void send(Map<String, dynamic> message) => _open?.send(message);

  GeminiLiveSocket? get _open => _closed ? null : _socket;

  void close() {
    _closed = true;
    _socket?.close();
  }

  void _read(Map<String, dynamic> message) {
    switch (message) {
      case {"sessionResumptionUpdate": {"newHandle": final String handle}}:
        if (handle.isNotEmpty) _resumeWith = handle;
      // This socket is about to be closed: the next is opened under it.
      case {"goAway": _}:
        if (_resumeWith != null) unawaited(_resume());
      default:
        _onMessage(message);
    }
  }

  /// A socket that closed: the conversation's own is taken up again where
  /// the service said how, and ends it otherwise.
  void _dropped(GeminiLiveSocket socket) {
    if (socket != _socket || _closed || _resuming) return;
    if (_resumeWith == null) {
      return _onEnded(socket.closeReason ?? "The call dropped.");
    }
    unawaited(_resume());
  }

  Future<void> _resume() async {
    if (_resuming) return;
    _resuming = true;
    try {
      await connect();
    } catch (e) {
      if (!_closed) _onEnded(voiceErrorText(e));
    } finally {
      _resuming = false;
    }
  }
}
