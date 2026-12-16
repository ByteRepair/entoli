import "package:flutter_riverpod/flutter_riverpod.dart";

/// Something listening through the device's microphone: voice mode, or the
/// composer's dictation.
abstract interface class MicrophoneHolder {
  /// Give it up, done once it is let go. One that already has says so at once.
  Future<void> handOver();
}

/// The device's one microphone, and which of voice mode and dictation has it:
/// each takes it off the other.
class Microphone {
  MicrophoneHolder? _holder;
  MicrophoneHolder? get holder => _holder;

  /// Every holder before this one having let go. The last may never have
  /// opened it while an earlier one is still closing.
  Future<void> _cleared = Future.value();

  /// Give it to [holder], at once as far as any other is concerned and done
  /// once those before it have let go. False where another has taken it
  /// meanwhile.
  Future<bool> take(MicrophoneHolder holder) async {
    final before = _holder;
    _holder = holder;
    if (before != null && before != holder) {
      _cleared = Future.wait([_cleared, before.handOver()]);
    }
    await _cleared;
    return _holder == holder;
  }

  /// Only its own claim: one shutting down after another has taken over must
  /// not take the new one's microphone away with it.
  void release(MicrophoneHolder holder) {
    if (_holder == holder) _holder = null;
  }
}

final microphoneProvider = Provider<Microphone>((ref) => Microphone());
