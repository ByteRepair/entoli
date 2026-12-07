import "package:flutter/material.dart";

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

  final bool mixed;

  /// What a tap on [value] turns it to.
  static bool next(bool? value) => value != true;

  @override
  Widget build(BuildContext context) =>
      mixed ? _MixedSwitch(onChanged: onChanged) : super.build(context);
}

/// The middle state, drawn to the Material 3 switch's measures: an off
/// track with the thumb between the off and on sizes, centred. Flutter's
/// switch has no third position to put its own thumb in.
class _MixedSwitch extends StatelessWidget {
  const _MixedSwitch({required this.onChanged});

  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final colours = Theme.of(context).colorScheme;
    final enabled = onChanged != null;
    final outline = enabled
        ? colours.outline
        : colours.onSurface.withValues(alpha: 0.12);
    return Semantics(
      toggled: false,
      mixed: true,
      enabled: enabled,
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
        child: GestureDetector(
          onTap: enabled ? () => onChanged!(true) : null,
          child: SizedBox(
            width: 52,
            height: 48,
            child: Center(
              child: Container(
                width: 52,
                height: 32,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: colours.surfaceContainerHighest.withValues(
                    alpha: enabled ? 1 : 0.12,
                  ),
                  border: Border.all(color: outline, width: 2),
                  borderRadius: BorderRadius.circular(16),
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
              ),
            ),
          ),
        ),
      ),
    );
  }
}
