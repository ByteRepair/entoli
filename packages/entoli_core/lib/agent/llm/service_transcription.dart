import "dart:async";

import "package:flutter/foundation.dart" show protected;

import "../../model/voice.dart";

/// A service that writes down what it hears and answers nothing. How it is
/// reached is the subclass's; when its microphone is open, and how it ends, is
/// here.
abstract class ServiceTranscription implements ListeningSession {
  final _events = StreamController<VoiceEvent>();
  var _listening = false;

  @override
  Stream<VoiceEvent> get events => _events.stream;

  @protected
  bool get listening => _listening;

  @protected
  bool get closed => _events.isClosed;

  @protected
  void report(VoiceEvent event) {
    if (!closed) _events.add(event);
  }

  /// The service went away: a failure while the user talks, and otherwise
  /// only that no more is coming.
  @protected
  void dropped([String? reason]) => report(
    listening
        ? VoiceFailed(reason ?? "The transcription dropped.")
        : const VoiceHeardOut(),
  );

  /// Opens the microphone, shut, and the way to the service.
  @protected
  Future<void> open();

  @protected
  void setMicrophone(bool on);

  /// Lets go of what [open] opened, however far it got.
  @protected
  Future<void> release();

  /// Opens it, and answers this. Lets go of it all where something refused.
  Future<ListeningSession> start() async {
    try {
      await open();
      return this;
    } catch (_) {
      await dispose();
      rethrow;
    }
  }

  @override
  Future<void> setListening(bool on, {bool finish = false}) async {
    if (closed || on == _listening) return;
    _listening = on;
    setMicrophone(on);
  }

  @override
  Future<void> dispose() async {
    if (closed) return;
    unawaited(_events.close());
    await release();
  }
}
