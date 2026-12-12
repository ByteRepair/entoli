import "package:entoli_core/model/l10n/translation.dart";
import "package:flutter/material.dart";
import "package:entoli_core/view/theme.dart";

import "../../app/voice_controller.dart";
import "../../core/l10n/translation.dart";

/// How voice mode's state is said and coloured.

/// What the screen says this is. The two words for a shut microphone are the
/// state's rather than the status's, which is why it is not all on the enum —
/// and they are two because a microphone waiting to be asked was never
/// paused.
extension VoiceWord on VoiceViewState {
  Phrase get word => hushed
      ? (pushToTalk
            ? Phrase((tr) => tr.chat.ready)
            : Phrase((tr) => tr.chat.paused))
      : status.word;
}

extension VoiceStatusWord on VoiceStatus {
  Phrase get word => switch (this) {
    VoiceStatus.off => Phrase((tr) => tr.common.off),
    VoiceStatus.starting => Phrase((tr) => tr.chat.starting),
    VoiceStatus.listening => Phrase((tr) => tr.chat.listening),
    VoiceStatus.thinking => Phrase((tr) => tr.transcript.thinking),
    VoiceStatus.speaking => Phrase((tr) => tr.chat.speaking),
    VoiceStatus.failed => Phrase((tr) => tr.chat.failed),
  };
}

/// What voice mode is drawn in, asked once by everything that draws it: the
/// orb, the dot beside the word, and the button that stops a reply.
Color voiceColour(VoiceViewState state, ThemeData theme) =>
    switch (state.status) {
      VoiceStatus.failed => theme.colorScheme.error,
      // Paused reads as off rather than as a state of listening, since that is
      // what it is: the device has stopped recording.
      _ when state.hushed => theme.colorScheme.onSurfaceVariant,
      VoiceStatus.speaking => spokenColour(theme.brightness),
      _ => heardColour(theme.brightness),
    };
