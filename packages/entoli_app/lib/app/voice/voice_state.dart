import "package:flutter/foundation.dart" show ValueListenable;

/// What voice mode is doing, which is what the voiceprint draws.
enum VoiceStatus {
  /// Not in voice mode, and no dock: the state a controller is built in and
  /// returns to.
  off,

  /// Loading the models and opening the microphone, or placing the call.
  starting,
  listening,

  /// A turn is running and nothing has been said back yet.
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
    this.hearing = false,
    this.paused = false,
    this.pushToTalk = false,
    this.chatId,
  });

  final VoiceStatus status;
  final String? error;

  /// The chat this session is speaking into, or null before the first word has
  /// made one, when its place is the new-chat screen.
  final String? chatId;

  /// The microphone is shut. Not one of the [status] values: a turn can be
  /// running and its reply being read out while the microphone is off, and
  /// those are what the status is for.
  final bool paused;

  /// The microphone is only open while the Talk button is held, which is the
  /// setting rather than anything the session decided. Here because it changes
  /// what [paused] *means* — a shut microphone waiting to be asked rather than
  /// one the user muted — and the controls and the word both have to say the
  /// right one.
  final bool pushToTalk;

  /// How loud whoever is talking is, where that is known. Held here rather than
  /// folded into [status] so the voiceprint can follow it without the dock
  /// rebuilding for every audio frame.
  final ValueListenable<double>? level;

  /// The microphone is open.
  final bool hearing;

  /// In voice mode, one that failed included: where the dock stands.
  bool get isUp => status != VoiceStatus.off;

  bool get isOn => status != VoiceStatus.off && status != VoiceStatus.failed;
}
