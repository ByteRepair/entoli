import "dart:async";

import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/voice.dart";
import "package:flutter/foundation.dart" show ValueListenable;

/// The hearing of a driver whose model has none: a [ListeningSession], made
/// the first time the microphone opens. One that cannot be had ends nothing.
class Ears {
  Ears(this._listen, {required this._heard, required this._deafened});

  final Future<ListeningSession> Function() _listen;
  final void Function(String words) _heard;
  final void Function(Deafened) _deafened;

  Future<ListeningSession?>? _session;
  ListeningSession? _open;
  StreamSubscription<VoiceEvent>? _events;
  var _on = false;
  var _closed = false;

  ValueListenable<double>? get level => _open?.level;

  Future<void> set(bool on, {required bool finish}) async {
    if (on == _on) return;
    _on = on;
    final session = await (on ? _session ??= _start() : _session);
    await session?.setListening(_on, finish: finish);
  }

  Future<ListeningSession?> _start() async {
    try {
      final session = await _listen();
      if (session is StreamingSession && !_closed) await session.open();
      if (_closed) {
        await session.dispose();
        return null;
      }
      _events = session.events.listen((event) {
        switch (event) {
          case VoiceHeard(:final text):
            _heard(text);
          case VoiceFailed(:final message):
            unawaited(_lose(LiveFailure(message)));
          default:
        }
      });
      return _open = session;
    } catch (e) {
      await _lose(e);
      return null;
    }
  }

  /// The next time the microphone opens tries again.
  Future<void> _lose(Object why) async {
    if (_closed) return;
    logFailure("cephalon", "the microphone was lost", why);
    _on = false;
    _session = null;
    _deafened(Deafened(LiveFailure.wordsOf(why)));
    await _let();
  }

  Future<void> _let() async {
    final session = _open;
    _open = null;
    await _events?.cancel();
    await session?.dispose();
  }

  Future<void> close() {
    _closed = true;
    return _let();
  }
}
