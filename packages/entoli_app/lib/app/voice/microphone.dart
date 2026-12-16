import "package:flutter_riverpod/flutter_riverpod.dart";

/// Something listening through the device's microphone: voice mode, or the
/// composer's dictation.
abstract interface class MicrophoneHolder {
  /// Give it up, done once it is let go. One that already has says so at once.
  Future<void> handOver();
}

/// The device's one microphone, and the session that has it: each takes it off
/// the one before, whether that was voice mode or dictation.
class Microphone {
  MicrophoneHolder? _holder;

  /// Every holder before this one having let go. The last may never have
  /// opened it while an earlier one is still closing.
  Future<void> _cleared = Future.value();

  /// Give it to [holder], at once as far as any other is concerned and done
  /// once those before it have let go. By then it may have been told to hand
  /// over itself.
  Future<void> take(MicrophoneHolder holder) {
    final before = _holder;
    _holder = holder;
    return _cleared = Future.wait([_cleared, ?before?.handOver()]);
  }
}

final microphoneProvider = Provider<Microphone>((ref) => Microphone());
