import "package:entoli_core/view/translation.dart";
import "package:flutter/material.dart";

import "../../../core/l10n/translation.dart";

/// The composer's two ways to speak instead of type: dictate into the field,
/// or talk in voice mode.
///
/// While not [visible] they give their width back to the field, animated.
class SpeechButtons extends StatelessWidget {
  const SpeechButtons({
    super.key,
    required this.visible,
    required this.onTranscribe,
    required this.onVoice,
  });

  final bool visible;
  final VoidCallback onTranscribe;
  final VoidCallback onVoice;

  @override
  Widget build(BuildContext context) => AnimatedSize(
    duration: const Duration(milliseconds: 180),
    curve: Curves.easeOut,
    child: visible ? _buttons(context) : const SizedBox.shrink(),
  );

  Widget _buttons(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      const SizedBox(width: 4),
      IconButton(
        onPressed: onTranscribe,
        icon: const Icon(Icons.mic_none),
        tooltip: context.tr.chat.transcribe,
      ),
      IconButton(
        onPressed: onVoice,
        icon: const Icon(Icons.graphic_eq),
        tooltip: context.tr.chat.voiceMode,
      ),
    ],
  );
}
