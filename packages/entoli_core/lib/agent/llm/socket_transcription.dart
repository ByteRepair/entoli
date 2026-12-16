import "dart:async";
import "dart:typed_data";

import "package:flutter/foundation.dart" show ValueListenable, protected;

import "../../model/live_voice.dart";
import "../../model/voice.dart";
import "live_socket.dart";
import "service_transcription.dart";

/// A [ServiceTranscription] over a socket, which is sent the samples. How to
/// open one and what it answers is the subclass's.
abstract class SocketTranscription<S extends LiveSocket>
    extends ServiceTranscription {
  SocketTranscription(this._audio);

  final LiveAudio _audio;
  StreamSubscription<Uint8List>? _hearing;

  /// The one being spoken into, null where the next has to be opened.
  /// [_sockets] also holds those whose last words are still to come.
  S? _socket;
  final _sockets = <S>{};

  var _connecting = false;

  /// What was said while there was no socket to take it.
  final _held = <Uint8List>[];

  @protected
  Future<S> connect();

  @protected
  void read(S socket, Map<String, dynamic> message);

  @override
  ValueListenable<double> get level => _audio.level;

  @override
  Future<void> begin() async {
    await _audio.open(speaker: false);
    await _take();
    if (closed) return;
    _hearing = _audio.heard.listen(
      _hear,
      onError: (Object e) => report(VoiceFailed(LiveFailure.wordsOf(e))),
    );
  }

  void _hear(Uint8List samples) {
    if (_socket case final socket?) {
      socket.hear(samples);
    } else if (_connecting) {
      _held.add(samples);
    }
  }

  Future<void> _take() async {
    final socket = await connect();
    if (closed) return socket.close();
    _socket?.endAudio();
    _socket = socket;
    _sockets.add(socket);
    socket.messages.listen((message) {
      if (!closed) read(socket, message);
    }, onDone: () => _dropped(socket));
  }

  /// Goes on in a socket of its own.
  @protected
  Future<void> renew() async {
    if (_connecting) return;
    // Nothing is being said: the next is opened once something is.
    if (!listening) {
      _socket = null;
      return;
    }
    _connecting = true;
    try {
      await _take();
      _held.forEach(_hear);
      // Shut while it connected, with nothing to say so to.
      if (!listening) _endAudio();
    } catch (e) {
      report(VoiceFailed(LiveFailure.wordsOf(e)));
    } finally {
      _connecting = false;
      _held.clear();
    }
  }

  /// [socket] has no more words to give. The last of them, unless the user is
  /// talking into another or it has its own still to come.
  @protected
  void heardOut(S socket) {
    if (!_sockets.remove(socket)) return;
    socket.close();
    if (!listening && !_connecting && _sockets.isEmpty) {
      report(const VoiceHeardOut());
    }
  }

  void _dropped(S socket) {
    // [release] closing it, which is going through them.
    if (closed) return;
    if (socket != _socket) return heardOut(socket);
    _sockets.remove(socket);
    _socket = null;
    if (!_connecting) dropped(socket.closeReason);
  }

  void _endAudio() {
    final socket = _socket;
    if (socket == null) return;
    socket.endAudio();
    if (!socket.reusable) _socket = null;
  }

  @override
  void setMicrophone(bool on) {
    if (!on) {
      _audio.releaseMicrophone();
      return _endAudio();
    }
    _audio.setMicrophone(true);
    if (_socket == null) unawaited(renew());
  }

  @override
  Future<void> release() async {
    await _hearing?.cancel();
    for (final socket in _sockets) {
      socket.close();
    }
    await _audio.close();
  }
}
