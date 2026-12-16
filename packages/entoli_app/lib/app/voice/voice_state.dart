import "package:flutter/foundation.dart";

/// What voice mode is doing, which is what the screen draws.
enum VoiceStatus {
  /// Not in voice mode. The state a controller is built in and returns to.
  off,

  /// Loading the models and opening the microphone.
  starting,
  listening,

  /// A turn is running and nothing is being said.
  thinking,
  speaking,

  /// Something went wrong that voice mode cannot carry on past. [VoiceViewState.error]
  /// says what.
  failed,
}

class VoiceViewState {
  const VoiceViewState({
    this.status = VoiceStatus.off,
    this.error,
    this.level,
    this.paused = false,
    this.chatId,
  });

  final VoiceStatus status;
  final String? error;

  /// The chat this session is speaking into, or null before the first word has
  /// made one, which the `VoiceSeat` follows.
  final String? chatId;

  /// The microphone is shut. Not one of the [status] values: a turn can be
  /// running and its reply being read out while the microphone is off, and
  /// those are what the status is for.
  final bool paused;

  /// How loud the microphone is. Held here rather than folded into [status] so
  /// the voiceprint can follow it without the dock rebuilding for every audio
  /// frame.
  final ValueListenable<double>? level;

  bool get isOn => status != VoiceStatus.off && status != VoiceStatus.failed;

  /// It would be the user's turn and they are muted, which is the one look
  /// that is about the state rather than the status. The agent at work or
  /// talking is not muted with them, and goes on looking so.
  bool get hushed => paused && status == VoiceStatus.listening;
}
