import "package:entoli_core/model/room/room_state.dart";
import "package:flutter/foundation.dart" show ValueListenable;

import "../hosted_chat.dart";
import "voice_state.dart";

/// How a voice session is held, chosen once as it starts. What every session
/// has whichever way it is held — the one microphone, the chat it makes, the
/// foreground hold — is the controller's.
abstract interface class VoiceDialogue {
  /// What the voiceprint follows in [status]: how loud whoever is talking is.
  /// Null where that is not known.
  ValueListenable<double>? levelIn(VoiceStatus status);

  /// Opens the devices. Throws where it cannot, and leaves nothing open where
  /// it was closed meanwhile.
  Future<void> open();

  /// Whether the microphone is open in [status] with nobody holding it open
  /// or shut.
  bool hearsDuring(VoiceStatus status);

  /// Asked after every change of state, so most calls change nothing.
  /// [finish] where the user shut it, having finished talking.
  void setMicrophone(bool on, {required bool finish});

  /// The chat changed.
  void follow(ChatViewState? was, ChatViewState now);

  /// Stop the reply being spoken, the conversation going on.
  Future<void> hush();

  Future<void> close();
}

/// What a [VoiceDialogue] acts on: the session it is held in.
abstract interface class VoiceStage {
  VoiceStatus get status;

  bool get isOn;

  /// The chat being spoken into, null until the first words make one.
  HostedChat? get chat;

  ChatViewState? get view;

  /// [chat], made where there is none. Null where it could not be, which the
  /// session then says.
  Future<HostedChat?> openChat();

  /// Nothing once the session is over.
  void show(VoiceStatus status, {String? error});

  /// The session cannot go on: shut it down, saying [error].
  Future<void> fail(String error);
}
