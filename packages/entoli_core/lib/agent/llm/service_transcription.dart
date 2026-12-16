import "dart:async";

import "package:flutter/foundation.dart" show protected;

import "../../model/l10n/translation.dart";
import "../../model/live_voice.dart";
import "../../model/voice.dart";

/// A service that writes down what it hears and answers nothing. How it is
/// reached is the subclass's; when its microphone is open, and how it ends, is
/// here.
abstract class ServiceTranscription implements StreamingSession {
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
        ? VoiceFailed(
            reason == null
                ? Phrase((tr) => tr.model.theTranscriptionDropped)
                : Verbatim(reason),
          )
        : const VoiceHeardOut(),
  );

  /// Opens the microphone, shut, and the way to the service.
  @protected
  Future<void> begin();

  /// Off lets the device go: the user has finished, and only waits for what
  /// they said to be written.
  @protected
  void setMicrophone(bool on);

  /// Lets go of what [begin] opened, however far it got.
  @protected
  Future<void> release();

  @override
  Future<void> open() async {
    try {
      await begin();
      if (closed) throw LiveFailure.over;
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
