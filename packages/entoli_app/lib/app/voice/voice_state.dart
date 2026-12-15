import "package:entoli_core/model/caption.dart";
import "package:flutter/foundation.dart" show ValueListenable;

/// What voice mode is doing, which is what the orb draws.
enum VoiceStatus {
  /// Not in voice mode. The state a controller is built in and returns to.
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
    this.captions,
    this.paused = false,
    this.pushToTalk = false,
    this.chatId,
  });

  final VoiceStatus status;
  final String? error;

  /// The chat this session is speaking into, or null before the first word has
  /// made one. What the title and the transcript are drawn from, since a
  /// session started from the new-chat screen has no chat to be keyed on.
  final String? chatId;

  /// The microphone is shut. Not one of the [status] values: a turn can be
  /// running and its reply being read out while the microphone is off, and
  /// those are what the status is for.
  final bool paused;

  /// The microphone is only open while the Talk button is held, which is the
  /// setting rather than anything the session decided. Here because it changes
  /// what [paused] *means* — a shut microphone waiting to be asked rather than
  /// one the user muted — and the controls and the word under the orb both
  /// have to say the right one.
  final bool pushToTalk;

  /// How loud whoever is talking is, where that is known. Held here rather than
  /// folded into [status] so the orb can follow it without the transcript
  /// rebuilding for every audio frame.
  final ValueListenable<double>? level;

  /// What a live conversation is saying that is not in the chat yet, apart
  /// for the same reason. Null where there is none.
  final ValueListenable<List<Caption>>? captions;

  bool get isOn => status != VoiceStatus.off && status != VoiceStatus.failed;

  /// The microphone is shut and nothing is being said, which is the one look
  /// that is about the state rather than the status.
  bool get hushed => paused && status != VoiceStatus.speaking;
}
