import "package:entoli_core/view/edition.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/notice.dart";
import "package:entoli_core/view/widgets/unfold.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../../app/voice/dictation.dart";
import "../../../core/l10n/translation.dart";
import "../../voice/voice_setup.dart";
import "../../voice/widgets/voiceprint.dart";
import "tucked.dart";

/// The composer's microphone: pressed, it turns into an X and the user's voice
/// is drawn in a box that slides out of its left side. Keyed by its dictation,
/// which it is over for as long as it is there.
class DictationButton extends ConsumerStatefulWidget {
  const DictationButton(this.dictation, {super.key});

  final Dictation dictation;

  @override
  ConsumerState<DictationButton> createState() => _DictationButtonState();
}

class _DictationButtonState extends ConsumerState<DictationButton> {
  late final _dictation = widget.dictation;

  @override
  void initState() {
    super.initState();
    _dictation.addListener(_sayError);
  }

  @override
  void dispose() {
    _dictation.removeListener(_sayError);
    super.dispose();
  }

  /// Said where it was not the user who ended it.
  void _sayError() {
    if (_dictation.state case DictationOff(:final error?)) {
      say(context, error.said(context.tr));
    }
  }

  Future<void> _toggle() async {
    if (!_dictation.isOn && !await haveDictationModel(context, ref)) return;
    if (mounted) await _dictation.toggle();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _dictation,
    builder: (context, _) => _button(_dictation.state),
  );

  Widget _button(DictationState state) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Tucked(shown: state.isOn, child: _VoiceBox(state)),
      IconButton(
        onPressed: _toggle,
        icon: AnimatedSwitcher(
          duration: unfoldDurationOf(context),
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
    final (motion, level) = switch (state) {
      DictationOff() => (VoiceprintMotion.still, null),
      DictationStarting() => (VoiceprintMotion.working, null),
      DictationListening(:final level) => (VoiceprintMotion.heard, level),
    };
    return Container(
      width: 72,
      height: 32,
      margin: const EdgeInsets.only(left: 4),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(Corners.row),
      ),
      child: VoiceBars(motion: motion, level: level, colour: scheme.primary),
    );
  }
}
