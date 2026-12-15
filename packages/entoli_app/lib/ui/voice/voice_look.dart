import "package:entoli_core/model/l10n/translation.dart";
import "package:flutter/material.dart";

import "../../app/voice_controller.dart";
import "../../core/l10n/translation.dart";
import "bar_motion.dart";

/// What a state of voice mode looks like, said once for everything that draws
/// it: the word for it, what to know beside that, the colour its bars are in
/// and how they move.
class VoiceLook {
  const VoiceLook._(this.word, this.colour, this.motion, {this.hint});

  factory VoiceLook.of(VoiceViewState state) => switch (state.status) {
    VoiceStatus.off => VoiceLook._(
      Phrase((tr) => tr.common.off),
      (scheme) => scheme.outline,
      const StillBars(),
    ),
    VoiceStatus.starting => VoiceLook._(
      Phrase((tr) => tr.chat.starting),
      (scheme) => scheme.onSurfaceVariant,
      const RisingBars(),
    ),
    // Waiting to be asked is not the same as paused by the user.
    VoiceStatus.listening when state.paused => VoiceLook._(
      state.pushToTalk
          ? Phrase((tr) => tr.chat.ready)
          : Phrase((tr) => tr.chat.paused),
      (scheme) => scheme.outline,
      const StillBars(),
      hint:
          _errorOf(state) ??
          (state.pushToTalk ? Phrase((tr) => tr.chat.holdToTalk) : null),
    ),
    VoiceStatus.listening => VoiceLook._(
      Phrase((tr) => tr.chat.listening),
      (scheme) => scheme.onSurface,
      const VoicedBars(unknown: 0),
      hint: _errorOf(state),
    ),
    VoiceStatus.thinking => VoiceLook._(
      Phrase((tr) => tr.transcript.thinking),
      (scheme) => scheme.secondary,
      const TravellingBars(),
      hint: _hintOf(state, Phrase((tr) => tr.chat.speakToSteerTheAgent)),
    ),
    VoiceStatus.speaking => VoiceLook._(
      Phrase((tr) => tr.chat.speaking),
      (scheme) => scheme.primary,
      const VoicedBars(unknown: 0.5),
      hint: _hintOf(state, Phrase((tr) => tr.chat.speakToInterrupt)),
    ),
    VoiceStatus.failed => VoiceLook._(
      Phrase((tr) => tr.chat.failed),
      (scheme) => scheme.error,
      const StillBars(),
      hint: _errorOf(state),
    ),
  };

  static Phrase? _errorOf(VoiceViewState state) => switch (state.error) {
    final error? => Verbatim(error),
    null => null,
  };

  /// What [speaking] does now, where the microphone is open for it. Not while
  /// Talk is held, which is speaking already.
  static Phrase? _hintOf(VoiceViewState state, Phrase speaking) =>
      _errorOf(state) ?? (state.hearing && !state.pushToTalk ? speaking : null);

  final Phrase word;

  /// What went wrong where something did, whatever the state: a reply that
  /// failed leaves the conversation going on.
  final Phrase? hint;
  final Color Function(ColorScheme scheme) colour;
  final BarMotion motion;
}
