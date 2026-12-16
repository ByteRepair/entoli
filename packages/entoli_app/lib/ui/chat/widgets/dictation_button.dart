import "package:entoli_core/view/edition.dart";
import "package:entoli_core/view/translation.dart";
import "package:flutter/material.dart";

import "../../../app/voice/dictation.dart";
import "../../../core/l10n/translation.dart";
import "../../voice/widgets/voiceprint.dart";
import "tucked.dart";

/// The composer's microphone: pressed, it turns into an X and the user's voice
/// is drawn in a box that slides out of its left side.
class DictationButton extends StatelessWidget {
  const DictationButton({
    super.key,
    required this.state,
    required this.onPressed,
  });

  final DictationState state;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Tucked(shown: state.isOn, child: _VoiceBox(state)),
      IconButton(
        onPressed: onPressed,
        icon: AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          transitionBuilder: _turn,
          child: state.isOn
              ? const Icon(Icons.close, key: ValueKey("stop"))
              : const Icon(Icons.mic_none, key: ValueKey("start")),
        ),
        tooltip: state.isOn
            ? context.tr.chat.stopDictating
            : context.tr.chat.dictate,
      ),
    ],
  );

  /// One icon turns into the other rather than being replaced by it.
  static Widget _turn(Widget icon, Animation<double> animation) =>
      RotationTransition(
        turns: Tween(begin: 0.75, end: 1.0).animate(animation),
        child: ScaleTransition(
          scale: animation,
          child: FadeTransition(opacity: animation, child: icon),
        ),
      );
}

class _VoiceBox extends StatelessWidget {
  const _VoiceBox(this.state);

  final DictationState state;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 72,
      height: 32,
      margin: const EdgeInsets.only(left: 4),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(Corners.row),
      ),
      child: VoiceBars(
        motion: switch (state) {
          DictationOff() => VoiceprintMotion.still,
          DictationStarting() => VoiceprintMotion.working,
          DictationListening() => VoiceprintMotion.heard,
        },
        level: switch (state) {
          DictationListening(:final level) => level,
          _ => null,
        },
        colour: scheme.primary,
      ),
    );
  }
}
