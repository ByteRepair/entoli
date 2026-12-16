import "dart:async";
import "dart:convert";

import "package:web_socket_channel/web_socket_channel.dart";

import "../../model/formatting.dart" show nonBlank;
import "../../model/l10n/translation.dart";
import "../../model/live_voice.dart";
import "../../model/log.dart";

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
    required this._dial,
  });

  final Uri _endpoint;
  final LiveDial _dial;

  /// What a socket is opened with, before the handle it resumes under.
  final Map<String, dynamic> _setup;

  final void Function(Map<String, dynamic> message) _onMessage;

  /// The conversation is over, and not by [close].
  final void Function(Phrase why) _onEnded;

  static const _connectWithin = Duration(seconds: 15);

  /// Null while there is none to send on, when what is sent waits in
  /// [_unsent] for the next.
  WebSocketChannel? _socket;
  final _unsent = <String>[];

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
    final taken = Completer<void>();
    final WebSocketChannel socket;
    try {
      socket = await _dial(_endpoint);
    } catch (e) {
      logFailure("voice", "the live socket did not open", e.runtimeType);
      throw LiveFailure.notConnected;
    }
    socket.stream.listen(
      (frame) {
        final message = _decoded(frame);
        if (message == null) return;
        if (!taken.isCompleted && message.containsKey("setupComplete")) {
          return taken.complete();
        }
        if (socket == _socket) _read(message);
      },
      onError: (Object e) {
        // Its kind alone, since the address it may quote holds the key.
        logFailure("voice", "the live socket failed", e.runtimeType);
        _dropped(socket, taken);
      },
      onDone: () => _dropped(socket, taken),
      cancelOnError: true,
    );
    final setup = {
      ..._setup,
      "sessionResumption": {"handle": ?_resumeWith},
    };
    _resumeWith = null;
    socket.sink.add(jsonEncode({"setup": setup}));
    await taken.future.timeout(
      _connectWithin,
      onTimeout: () {
        unawaited(socket.sink.close());
        throw LiveFailure.notConnected;
      },
    );
    // Closed while it connected: nothing else would close this one.
    if (_closed) {
      unawaited(socket.sink.close());
      throw LiveFailure.over;
    }
    final last = _socket;
    _socket = socket;
    _unsent
      ..forEach(socket.sink.add)
      ..clear();
    unawaited(last?.sink.close());
  }

  void send(Map<String, dynamic> message) {
    if (_closed) return;
    final frame = jsonEncode(message);
    _socket == null ? _unsent.add(frame) : _socket!.sink.add(frame);
  }

  /// Not waited on: the service may never answer the goodbye.
  void close() {
    _closed = true;
    unawaited(_socket?.sink.close());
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

  /// The service sends its JSON as text or as bytes.
  Map<String, dynamic>? _decoded(Object? frame) {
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

  /// A socket that closed: the conversation's own is taken up again where
  /// the service said how, and ends it otherwise.
  void _dropped(WebSocketChannel socket, Completer<void> taken) {
    // Empty where the service gave none.
    final why = nonBlank(socket.closeReason ?? "");
    if (!taken.isCompleted) {
      return taken.completeError(
        why == null ? LiveFailure.notConnected : LiveFailure(Verbatim(why)),
      );
    }
    if (socket != _socket || _closed) return;
    _socket = null;
    if (_resuming) return;
    if (_resumeWith == null) {
      return _onEnded(
        why == null ? Phrase((tr) => tr.model.theCallDropped) : Verbatim(why),
      );
    }
    unawaited(_resume());
  }

  Future<void> _resume() async {
    if (_resuming) return;
    _resuming = true;
    try {
      await connect();
    } catch (e) {
      if (!_closed) _onEnded(LiveFailure.wordsOf(e));
    } finally {
      _resuming = false;
    }
  }
}
