import "package:entoli_core/model/l10n/phrases.dart";
import "package:entoli_core/view/translation.dart";
import "package:flutter/material.dart";

import "../../../app/voice_controller.dart";
import "../../../core/l10n/phrases.dart";
import "../voice_look.dart";

/// The three things there are to do to a voice session: shut the microphone,
/// stop the reply being read out, and go back to typing.
///
/// One button each, because they are three different promises. All three were
/// the orb at first — which one a tap meant depended on the status, so the same
/// gesture stopped a reply, shut a microphone or did nothing at all, and
/// nothing on screen said any of it could be tapped.
class VoiceControls extends StatelessWidget {
  const VoiceControls({
    super.key,
    required this.state,
    required this.onMute,
    required this.onTalk,
    required this.onStop,
    required this.onDone,
  });

  final VoiceViewState state;

  /// Shut the microphone, or open it again.
  final VoidCallback onMute;

  /// Hold the microphone open, and let it go. Takes the microphone button's
  /// place under [VoiceViewState.pushToTalk] rather than standing beside it:
  /// both are the same promise about the microphone, made the other way round,
  /// and two of them would leave a muted session with a Talk button that could
  /// not be answered.
  final ValueChanged<bool> onTalk;

  /// Stop the reply. Dead unless there is one being read out.
  final VoidCallback onStop;

  /// Leave voice mode, which is the chat as it already was.
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final speaking = state.status == VoiceStatus.speaking;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      spacing: 28,
      children: [
        if (state.pushToTalk)
          _Key(
            icon: state.paused ? Icons.mic_none : Icons.mic,
            label: context.tr(ChatPhrase.talk),
            tooltip: context.tr(ChatPhrase.holdToTalk),
            held: !state.paused,
            onHold: state.isOn ? onTalk : null,
          )
        else
          _Key(
            icon: state.paused ? Icons.mic_off_outlined : Icons.mic_none,
            label: context.tr(
              state.paused ? ChatPhrase.listen : ChatPhrase.mute,
            ),
            tooltip: context.tr(
              state.paused
                  ? ChatPhrase.openTheMicrophone
                  : ChatPhrase.shutTheMicrophone,
            ),
            held: state.paused,
            onPressed: state.isOn ? onMute : null,
          ),
        _Key(
          icon: Icons.stop_rounded,
          label: context.tr(CommonPhrase.stop),
          tooltip: context.tr(ChatPhrase.stopTheReply),
          // The reply's own colour, so the one button that comes alive
          // mid-turn is lit in what is doing the talking.
          accent: speaking ? voiceColour(state, Theme.of(context)) : null,
          onPressed: speaking ? onStop : null,
        ),
        _Key(
          icon: Icons.keyboard_arrow_down_rounded,
          label: context.tr(CommonPhrase.done),
          tooltip: context.tr(ChatPhrase.backToTyping),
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
    this.onHold,
  });

  final IconData icon;
  final String label;
  final String tooltip;

  /// What to draw this one in while it has something to say. Null is the
  /// ordinary look.
  final Color? accent;

  /// Whether this is the button that is currently engaged: the muted
  /// microphone, and the Talk button while it is down.
  final bool held;

  final VoidCallback? onPressed;

  /// Pressed and released, for the one button that does its work while it is
  /// down. Pointer events rather than a long press: a gesture that has to be
  /// recognised before it fires is a gesture the microphone opens late for, and
  /// what is said in that half second is the half nobody hears.
  final ValueChanged<bool>? onHold;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final hold = onHold;
    // Held down rather than tapped, and an `IconButton` with nothing on
    // `onPressed` is a dead one — greyed, and no ink under the finger.
    final press = onPressed ?? (hold == null ? null : () {});
    final dead = press == null;
    final colour = accent ?? scheme.onSurface;
    Widget button = IconButton(
      onPressed: press,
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
    if (hold != null) {
      button = Listener(
        onPointerDown: (_) => hold(true),
        onPointerUp: (_) => hold(false),
        onPointerCancel: (_) => hold(false),
        child: button,
      );
    }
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
