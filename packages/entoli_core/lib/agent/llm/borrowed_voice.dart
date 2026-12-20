import "dart:async";

import "package:flutter/foundation.dart" show ValueListenable, ValueNotifier;

import "../../model/voice.dart";

/// Another's voice session, lent to a conversation held inside it: what it
/// hears is [pass]ed in by its owner, and it is spoken with where there is
/// one. Letting go of it leaves the devices as they are.
class BorrowedVoice implements VoiceSession {
  BorrowedVoice([this._owner]);

  final VoiceSession? _owner;
  final _events = StreamController<VoiceEvent>();

  void pass(VoiceEvent event) {
    if (!_events.isClosed) _events.add(event);
  }

  @override
  Stream<VoiceEvent> get events => _events.stream;

  @override
  ValueListenable<double> get level => _owner?.level ?? _silence;
  static final _silence = ValueNotifier(0.0);

  /// The owner's to open and shut.
  @override
  Future<void> setListening(bool on, {bool finish = false}) async {}

  @override
  Future<void> speak(String text) async => _owner?.speak(text);

  @override
  Future<void> stopSpeaking() async => _owner?.stopSpeaking();

  @override
  Future<void> dispose() async => unawaited(_events.close());
}
