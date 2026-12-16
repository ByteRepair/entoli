import "package:flutter_riverpod/flutter_riverpod.dart";

import "../read_aloud.dart";

/// Something listening through the device's microphone: voice mode, or the
/// composer's dictation.
abstract interface class MicrophoneHolder {
  /// Give the device up to a session that is starting.
  Future<void> handOver();
}

/// Whichever session is running, and null where none is. **One at a time is a
/// property of the device** — a `VoiceSession` is the microphone and a worker
/// isolate, and there is one of each — so it is written down here rather than
/// assumed from there being one page. Two are reachable: the assistant gesture
/// opens voice mode over whatever is on screen, a running session included.
///
/// The holder itself rather than a key, because a key is how a voice session
/// was opened and two can share one — see "How a session talks".
class RunningVoice extends Notifier<MicrophoneHolder?> {
  @override
  MicrophoneHolder? build() => null;

  /// Give [holder] the device, quieting whatever it would collide with: the
  /// message being read out, whose speech model would talk over it, and the
  /// session before it. Claimed first, so a session still loading is found by
  /// the next. False where another has taken it meanwhile.
  Future<bool> take(MicrophoneHolder holder) async {
    final before = state;
    state = holder;
    await ref.read(readAloudProvider.notifier).stop();
    await before?.handOver();
    return ref.mounted && identical(state, holder);
  }

  /// Only its own claim: a session shutting down after another has taken over
  /// must not take the new one's microphone away with it. And only while there
  /// is somewhere to release it to — a session is shut down from `onDispose`,
  /// which on the way out of the app runs after this has gone itself.
  void release(MicrophoneHolder holder) {
    if (ref.mounted && identical(state, holder)) state = null;
  }
}

final runningVoiceProvider = NotifierProvider<RunningVoice, MicrophoneHolder?>(
  RunningVoice.new,
);
