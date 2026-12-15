import "dart:async";

import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/view/edition.dart";
import "package:entoli_core/view/translation.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../app/voice_controller.dart";
import "../../core/l10n/translation.dart";
import "dock_key.dart";
import "voice_look.dart";
import "voiceprint.dart";

/// Voice mode, on screen: the voiceprint, the word for what it is doing, and
/// what there is to do about it. It lies on the desk, being pressed rather
/// than read, and stands where the composer does; see `VoiceSeat`.
class VoiceDock extends ConsumerWidget {
  const VoiceDock({super.key, this.low = false});

  /// In one row, under a question that needs the room.
  final bool low;

  static const _lowPrint = 40.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(voiceControllerProvider);
    final look = VoiceLook.of(state);
    final scheme = Theme.of(context).colorScheme;
    final print = Semantics(
      label: look.word.said(context.tr),
      child: Voiceprint(
        size: low
            ? _lowPrint
            // A window short of room gives the conversation most of it.
            : (MediaQuery.sizeOf(context).height * 0.12).clamp(56.0, 120.0),
        motion: look.motion,
        colour: look.colour(scheme),
        level: state.level,
      ),
    );
    final voice = ref.read(_controller);
    final keys = _keys(context.tr, state, voice);
    final dock = DecoratedBox(
      decoration: BoxDecoration(
        color: Edition.of(context).desk,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(Corners.sheet),
        ),
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      child: SafeArea(
        top: false,
        minimum: low
            ? const EdgeInsets.symmetric(horizontal: 16, vertical: 8)
            : const EdgeInsets.fromLTRB(16, 16, 16, 12),
        child: low ? _row(look, print, keys) : _column(look, print, keys),
      ),
    );
    return PopScope(
      canPop: false,
      // Back is Done, where there is no drawer open for it to close.
      onPopInvokedWithResult: (didPop, _) {
        final covered =
            ModalRoute.of(context)?.willHandlePopInternally ?? false;
        if (!didPop && !covered) unawaited(voice.stop());
      },
      child: dock,
    );
  }

  static final _controller = voiceControllerProvider.notifier;

  Widget _column(VoiceLook look, Widget print, List<DockKey> keys) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      print,
      const SizedBox(height: 10),
      _Words(look),
      const SizedBox(height: 10),
      ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Row(
          spacing: 8,
          children: [for (final key in keys) Expanded(child: DockButton(key))],
        ),
      ),
    ],
  );

  Widget _row(VoiceLook look, Widget print, List<DockKey> keys) => Row(
    spacing: 8,
    children: [
      print,
      const SizedBox(width: 4),
      Expanded(child: _Words(look, low: true)),
      for (final key in keys) DockIconButton(key),
    ],
  );

  /// One button each, because they are three different promises.
  static List<DockKey> _keys(
    Translations tr,
    VoiceViewState state,
    VoiceController voice,
  ) {
    final speaking = state.status == VoiceStatus.speaking;
    return [
      // The same promise about the microphone made the other way round, so one
      // takes the other's place.
      if (state.pushToTalk)
        DockKey(
          icon: state.paused ? Icons.mic_none : Icons.mic,
          label: tr.chat.talk,
          tooltip: tr.chat.holdToTalk,
          weight: state.paused ? DockWeight.line : DockWeight.wash,
          press: state.isOn ? Held(voice.talk) : null,
        )
      else
        DockKey(
          icon: state.paused ? Icons.mic_off_outlined : Icons.mic_none,
          label: state.paused ? tr.chat.listen : tr.chat.mute,
          tooltip: state.paused
              ? tr.chat.openTheMicrophone
              : tr.chat.shutTheMicrophone,
          weight: state.paused ? DockWeight.wash : DockWeight.line,
          press: state.isOn ? Tapped(voice.togglePaused) : null,
        ),
      DockKey(
        icon: Icons.stop_rounded,
        label: tr.common.stop,
        tooltip: tr.chat.stopTheReply,
        weight: speaking ? DockWeight.accent : DockWeight.line,
        press: speaking ? Tapped(voice.hush) : null,
      ),
      DockKey(
        icon: Icons.keyboard_arrow_down_rounded,
        label: tr.common.done,
        tooltip: tr.chat.backToTyping,
        press: Tapped(voice.stop),
      ),
    ];
  }
}

/// The word for what voice mode is doing, since motion cannot say `starting`
/// or `failed`, over what else there is to know.
class _Words extends StatelessWidget {
  const _Words(this.look, {this.low = false});

  final VoiceLook look;

  /// See [VoiceDock.low].
  final bool low;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final align = low ? TextAlign.start : TextAlign.center;
    final hint = look.hint?.said(context.tr);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The voiceprint's label says it.
        ExcludeSemantics(
          child: Text(
            look.word.said(context.tr),
            textAlign: align,
            style: theme.textTheme.titleSmall,
          ),
        ),
        // There with nothing to say too, so that the dock keeps its height as
        // the turns go by. The low one is as high as its print.
        if (hint != null || !low)
          Text(
            hint ?? "",
            textAlign: align,
            maxLines: low ? 2 : 4,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
      ],
    );
  }
}
