import "dart:async";
import "dart:typed_data";

import "package:flutter/foundation.dart" show ValueListenable, protected;

import "../../model/live_voice.dart";
import "../../model/voice.dart";
import "live_socket.dart";

/// A service that writes down, over a socket, the samples it is sent. What
/// its socket is and how it is spoken to is the subclass's.
abstract class SocketTranscription<S extends LiveSocket>
    implements ListeningSession {
  SocketTranscription(this._audio);

  final LiveAudio _audio;
  final _events = StreamController<VoiceEvent>();
  StreamSubscription<Uint8List>? _hearing;

  /// The one being spoken into, null where the next has to be opened.
  /// [_sockets] also holds those whose last words are still to come.
  S? _socket;
  final _sockets = <S>{};
  var _connecting = false;
  var _listening = false;
  var _closed = false;

  @protected
  Future<S> connect();

  /// Sends [samples] of the microphone, at [LiveAudio.heardRate].
  @protected
  void hear(S socket, Uint8List samples);

  /// Says nothing more is coming for now, so the last words are settled.
  /// Whether [socket] can be spoken into again after it.
  @protected
  bool endAudio(S socket);

  @protected
  void read(S socket, Map<String, dynamic> message);

  @override
  Stream<VoiceEvent> get events => _events.stream;

  @override
  ValueListenable<double> get level => _audio.level;

  @protected
  bool get listening => _listening;

  @protected
  void report(VoiceEvent event) {
    if (!_closed) _events.add(event);
  }

  /// Opens the microphone, shut, and the socket, and answers this. Lets go of
  /// both where either refused.
  Future<ListeningSession> start() async {
    try {
      await _audio.open(speaker: false);
      await _take();
    } catch (_) {
      await dispose();
      rethrow;
    }
    _hearing = _audio.heard.listen((samples) {
      if (_socket case final socket?) hear(socket, samples);
    });
    return this;
  }

  Future<void> _take() async {
    final socket = await connect();
    if (_closed) return socket.close();
    if (_socket case final last?) endAudio(last);
    _socket = socket;
    _sockets.add(socket);
    socket.messages.listen((message) {
      if (!_closed) read(socket, message);
    }, onDone: () => _dropped(socket));
  }

  /// Goes on in a socket of its own, what is said meanwhile held for it where
  /// there is none to take it.
  @protected
  Future<void> renew() async {
    if (_connecting) return;
    _connecting = true;
    final held = _socket == null;
    if (held) _hearing?.pause();
    try {
      await _take();
    } catch (e) {
      report(VoiceFailed(voiceErrorText(e)));
    } finally {
      _connecting = false;
      if (held) _hearing?.resume();
    }
  }

  void _dropped(S socket) {
    _sockets.remove(socket);
    if (socket != _socket) return;
    _socket = null;
    if (_connecting) return;
    report(
      _listening
          ? VoiceFailed(socket.closeReason ?? "The transcription dropped.")
          : const VoiceHeardOut(),
    );
  }

  @override
  Future<void> setListening(bool on, {bool finish = false}) async {
    if (_closed || on == _listening) return;
    _listening = on;
    _audio.setMicrophone(on);
    final socket = _socket;
    if (on) {
      if (socket == null) unawaited(renew());
    } else if (socket != null && !endAudio(socket)) {
      _socket = null;
    }
  }

  @override
  Future<void> dispose() async {
    if (_closed) return;
    _closed = true;
    await _hearing?.cancel();
    for (final socket in _sockets) {
      socket.close();
    }
    await _audio.close();
    unawaited(_events.close());
  }
}
