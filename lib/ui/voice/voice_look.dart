import "package:entoli_core/model/l10n/phrases.dart";
import "package:flutter/material.dart";
import "package:entoli_core/view/theme.dart";

import "../../app/voice_controller.dart";
import "../../core/l10n/phrases.dart";

/// How voice mode's state is said and coloured.

/// What the screen says this is. The two words for a shut microphone are the
/// state's rather than the status's, which is why it is not all on the enum —
/// and they are two because a microphone waiting to be asked was never
/// paused.
extension VoiceWord on VoiceViewState {
  Phrase get word => hushed
      ? (pushToTalk ? ChatPhrase.ready : ChatPhrase.paused)
      : status.word;
}

extension VoiceStatusWord on VoiceStatus {
  Phrase get word => switch (this) {
    VoiceStatus.off => CommonPhrase.off,
    VoiceStatus.starting => ChatPhrase.starting,
    VoiceStatus.listening => ChatPhrase.listening,
    VoiceStatus.thinking => TranscriptPhrase.thinking,
    VoiceStatus.speaking => ChatPhrase.speaking,
    VoiceStatus.failed => ChatPhrase.failed,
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
