import "package:entoli_core/view/translation.dart";
import "package:flutter/material.dart";

import "../../../app/voice_controller.dart";
import "../../../core/l10n/translation.dart";
import "../voice_look.dart";

/// The three things there are to do to a voice session: shut the microphone,
/// stop the reply being read out, and go back to typing.
///
/// One button each, because they are three different promises. One
/// target for all three would mean a different thing at each status, with
/// nothing on screen to say which.
class VoiceControls extends StatelessWidget {
  const VoiceControls({
    super.key,
    required this.state,
    required this.onMute,
    required this.onStop,
    required this.onDone,
  });

  final VoiceViewState state;

  /// Shut the microphone, or open it again.
  final VoidCallback onMute;

  /// Stop the reply. Dead unless there is one being read out.
  final VoidCallback onStop;

  /// Leave voice mode, which is the chat as it already was.
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final tr = context.tr;
    final speaking = state.status == VoiceStatus.speaking;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      spacing: 28,
      children: [
        _Key(
          icon: state.paused ? Icons.mic_off_outlined : Icons.mic_none,
          label: state.paused ? tr.chat.listen : tr.chat.mute,
          tooltip: state.paused
              ? tr.chat.openTheMicrophone
              : tr.chat.shutTheMicrophone,
          held: state.paused,
          onPressed: state.isOn ? onMute : null,
        ),
        _Key(
          icon: Icons.stop_rounded,
          label: tr.common.stop,
          tooltip: tr.chat.stopTheReply,
          // The reply's own colour, so the one button that comes alive
          // mid-turn is lit in what is doing the talking.
          accent: speaking ? voiceColour(state, Theme.of(context)) : null,
          onPressed: speaking ? onStop : null,
        ),
        _Key(
          icon: Icons.keyboard_arrow_down_rounded,
          label: tr.common.done,
          tooltip: tr.chat.backToTyping,
          onPressed: onDone,
        ),
      ],
    );
  }
}

class _Key extends StatelessWidget {
  const _Key({
    required this.icon,
    required this.label,
    required this.tooltip,
    this.accent,
    this.held = false,
    this.onPressed,
  });

  final IconData icon;
  final String label;
  final String tooltip;

  /// What to draw this one in while it has something to say. Null is the
  /// ordinary look.
  final Color? accent;

  /// Whether this is the button that is currently engaged: the muted
  /// microphone.
  final bool held;

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dead = onPressed == null;
    final colour = accent ?? scheme.onSurface;
    final button = IconButton(
      onPressed: onPressed,
      tooltip: tooltip,
      icon: Icon(icon),
      style: IconButton.styleFrom(
        fixedSize: const Size.square(52),
        shape: const CircleBorder(),
        foregroundColor: held ? scheme.onSecondaryContainer : colour,
        backgroundColor: held
            ? scheme.secondaryContainer
            : scheme.surfaceContainerLow,
        disabledForegroundColor: scheme.onSurface.withValues(alpha: 0.3),
        side: BorderSide(
          color: dead
              ? scheme.outlineVariant.withValues(alpha: 0.5)
              : accent?.withValues(alpha: 0.7) ?? scheme.outlineVariant,
        ),
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        button,
        const SizedBox(height: 6),
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: dead
                ? scheme.onSurface.withValues(alpha: 0.3)
                : scheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}
