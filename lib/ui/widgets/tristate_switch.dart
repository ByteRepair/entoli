import "package:entoli_core/view/translation.dart";
import "package:flutter/material.dart";

import "../../core/l10n/phrases.dart";

/// A [Switch] with a middle state: a null value draws the thumb in the middle
/// of the track, for a switch over a set that is partly on. The unlabelled
/// form of the Off / Inherit / On segmented control. A tap from the middle
/// turns it on.
class TristateSwitch extends Switch {
  const TristateSwitch({
    super.key,
    required bool? value,
    required super.onChanged,
  }) : mixed = value == null,
       super(value: value ?? false);

  /// Whether it is in the middle; [value] then reads false.
  final bool mixed;

  /// The real switch stays in the tree in every state, hidden under the
  /// middle track, so its size, tap target, focus and toggle role are the
  /// ones it always has and nothing remounts as the state changes.
  @override
  Widget build(BuildContext context) => Semantics(
    value: mixed ? context.tr(SettingsPhrase.partlyOn) : null,
    child: Stack(
      alignment: Alignment.center,
      children: [
        Opacity(opacity: mixed ? 0 : 1, child: super.build(context)),
        if (mixed)
          IgnorePointer(child: _MiddleTrack(enabled: onChanged != null)),
      ],
    ),
  );
}

/// An off track with the thumb centred, between the off and on thumb sizes:
/// Flutter's switch has no third position to put its own thumb in.
class _MiddleTrack extends StatelessWidget {
  const _MiddleTrack({required this.enabled});

  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final colours = Theme.of(context).colorScheme;
    return Container(
      width: 52,
      height: 32,
      alignment: Alignment.center,
      decoration: ShapeDecoration(
        color: colours.surfaceContainerHighest.withValues(
          alpha: enabled ? 1 : 0.12,
        ),
        shape: StadiumBorder(
          side: BorderSide(
            color: enabled
                ? colours.outline
                : colours.onSurface.withValues(alpha: 0.12),
            width: 2,
          ),
        ),
      ),
      child: Container(
        width: 20,
        height: 20,
        decoration: BoxDecoration(
          color: enabled
              ? colours.outline
              : colours.onSurface.withValues(alpha: 0.38),
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}
