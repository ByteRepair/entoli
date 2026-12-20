import "package:entoli_core/model/l10n/translation.dart" show Phrase;
import "package:entoli_core/model/room/room_state.dart";
import "package:entoli_core/transcript/turn_driver.dart";
import "package:flutter/foundation.dart" show ValueListenable;

import "../hosted_chat.dart";
import "voice_state.dart";

/// How a voice session talks with its chat, chosen as it starts by the style
/// the user picked. What every session has whichever way it is held — the one
/// microphone, the chat it makes, mute — is the controller's.
abstract interface class VoiceDialogue {
  /// Opens the devices, the microphone shut. Throws where it cannot, or
  /// where [close] came first.
  Future<void> open();

  /// How loud the microphone is. Null until [open] is done.
  ValueListenable<double>? get level;

  /// Whether the microphone is the user's while the session shows [status],
  /// with nobody holding it shut.
  bool hearsDuring(VoiceStatus status);

  /// Asked after every change of state, so most calls change nothing.
  /// [finish] where the user shut it, having finished talking.
  void setMicrophone(bool on, {required bool finish});

  /// The chat spoken into changed.
  void chatChanged(ChatViewState? was, ChatViewState now);

  /// Stop what is being said, the session going on.
  Future<void> hush();

  Future<void> close();
}

/// What a [VoiceDialogue] acts on: the session it is held in.
abstract interface class VoiceStage {
  VoiceStatus get status;

  bool get isOn;

  /// The chat spoken into as it stands, null before the first words made one.
  ChatViewState? get view;

  /// What answers the chat spoken into, null before the first words made one.
  TurnDriver? get driver;

  /// The chat spoken into, made on the first words. Null where it could not
  /// be, which the session then says.
  Future<HostedChat?> chat();

  void show(VoiceStatus status);

  /// The microphone cannot be had, for [why]: the session goes on, muted.
  void deafen(Phrase why);

  /// The session cannot go on: it is closed, saying [why], or that the
  /// conversation ended where nothing gave a reason.
  void fail([Phrase? why]);
}

extension AtWork on VoiceStage {
  /// Whether the agent is in the middle of a turn.
  bool get isWorking => view?.isRunning ?? false;

  /// What there is to show with nothing being said. A reply falls silent
  /// between its sentences and the tools it runs, which is not its end.
  VoiceStatus get unspoken =>
      isWorking ? VoiceStatus.thinking : VoiceStatus.listening;
}
