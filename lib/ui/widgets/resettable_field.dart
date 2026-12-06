import "package:flutter/material.dart";

/// Label of the option that stores `null`, meaning "inherit whatever the next
/// level up decides" — the app default for a chat, the backend default for the
/// app. Always the first entry in a list of options.
const defaultOptionLabel = "Default";

/// Label of the option that stores nothing at all: no provider, no model.
/// Distinct from [defaultOptionLabel], which resolves to something.
const noneOptionLabel = "None";

/// The reset affordance itself, shared by [ResettableField]'s layout and by
/// rows that carry a reset beside what they already trail.
class ResetButton extends StatelessWidget {
  const ResetButton({super.key, required this.onReset, this.resetLabel});

  /// Null where nothing is held to reset: the button's slot stays, empty, so
  /// the row does not shift as a value comes and goes.
  final VoidCallback? onReset;

  /// What the reset puts the field back on, named in the tooltip. Null is
  /// [defaultOptionLabel], the pairing's own name for what it restores.
  final String? resetLabel;

  @override
  Widget build(BuildContext context) {
    final onReset = this.onReset;
    final button = IconButton(
      icon: const Icon(Icons.settings_backup_restore),
      tooltip: onReset == null
          ? null
          : "Reset to ${resetLabel ?? defaultOptionLabel}",
      onPressed: onReset,
    );
    return onReset == null
        ? Visibility.maintain(visible: false, child: button)
        : button;
  }
}

/// A field paired with a button that puts it back on [resetLabel], drawn
/// where the level holds a value of its own — whatever that value is, one
/// equal to the default included, so a key a file carries can always be
/// cleared — and absent, its slot kept, where [onReset] is null.
class ResettableField extends StatelessWidget {
  const ResettableField({
    super.key,
    required this.child,
    required this.onReset,
    this.resetLabel = defaultOptionLabel,
  });

  final Widget child;
  final VoidCallback? onReset;

  /// What the reset puts the field back on, named in the tooltip. The
  /// provider-default pickers reset to that rather than to [defaultOptionLabel].
  final String resetLabel;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: child),
        const SizedBox(width: 4),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: ResetButton(onReset: onReset, resetLabel: resetLabel),
        ),
      ],
    );
  }
}

/// A settings field under its caption. Shared so the settings pages cannot
/// drift apart on spacing. [padding] is for the caller whose page already
/// insets itself — the agent editor's ListView carries the 16 — and defaults
/// to the settings row's own.
class LabelledField extends StatelessWidget {
  const LabelledField({
    super.key,
    required this.label,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
  });

  final String label;
  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Padding(
    padding: padding,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 12)),
        const SizedBox(height: 4),
        child,
      ],
    ),
  );
}

/// The one switch over a setting at one level. [value] is what the level
/// holds and [unset] what it answers holding nothing; the reset beside it,
/// there while the level holds a value, clears it. Where the level
/// [inherits], the caption names what nothing held resolves to, the way the
/// dropdown's `Default` entry does.
class ResettableSwitch extends StatelessWidget {
  const ResettableSwitch({
    super.key,
    required this.title,
    required this.value,
    required this.unset,
    required this.onChanged,
    this.subtitle,
    this.inherits = false,
    this.enabled = true,
    this.shownOff = false,
  });

  final String title;
  final String? subtitle;

  /// What the level holds, null where it holds nothing.
  final bool? value;
  final bool unset;

  /// Called with null by the reset.
  final ValueChanged<bool?> onChanged;
  final bool inherits;

  /// Whether the switch can be flipped; the reset stays live.
  final bool enabled;

  /// Drawn off and unflippable whatever is held: a switch under a master
  /// switch that is off. The reset stays live.
  final bool shownOff;

  @override
  Widget build(BuildContext context) {
    final field = ResettableField(
      onReset: value == null ? null : () => onChanged(null),
      child: SwitchListTile(
        title: Text(title),
        subtitle: subtitle == null ? null : Text(subtitle!),
        value: !shownOff && (value ?? unset),
        onChanged: enabled && !shownOff ? onChanged : null,
      ),
    );
    if (!inherits) return field;
    return LabelledField(
      label:
          "$title${value == null ? " — Default (${unset ? "on" : "off"})" : ""}",
      child: field,
    );
  }
}

/// The one dropdown over a setting at one level. Where [offersUnset], its
/// first entry stores null and names what null resolves to ([inherited]);
/// where not, [value] is what the level answers and [held] says whether it
/// holds it. The reset, there while the level holds a value, clears it.
class ResettableDropdown<T> extends StatelessWidget {
  const ResettableDropdown({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    this.inherited,
    this.offersUnset = true,
    this.held,
    this.description,
    this.disabled = const {},
  });

  final String label;
  final T? value;
  final String? inherited;
  final bool offersUnset;

  /// Whether the level holds a value; null reads it off [value].
  final bool? held;
  final String? description;

  /// In the order they should be offered; the `Default` entry leads them.
  final Map<T, String> options;

  /// Called with null by the reset and the `Default` entry.
  final ValueChanged<T?> onChanged;

  /// Options that cannot be selected. The entry is still shown, but greyed
  /// out, so the user knows it exists and what they need to enable it.
  final Set<T> disabled;

  @override
  Widget build(BuildContext context) {
    return LabelledField(
      label: label,
      child: ResettableField(
        onReset: (held ?? value != null) ? () => onChanged(null) : null,
        child: DropdownButtonFormField<T?>(
          key: ValueKey(value),
          initialValue: value,
          isExpanded: true,
          decoration: InputDecoration(
            helperText: description,
            helperMaxLines: 3,
          ),
          items: [
            if (offersUnset)
              DropdownMenuItem<T?>(
                value: null,
                child: Text(
                  inherited == null
                      ? defaultOptionLabel
                      : "$defaultOptionLabel ($inherited)",
                ),
              ),
            for (final entry in options.entries)
              DropdownMenuItem<T?>(
                value: entry.key,
                enabled: !disabled.contains(entry.key),
                child: Text(entry.value),
              ),
          ],
          onChanged: (picked) {
            if (offersUnset || picked != null) onChanged(picked);
          },
        ),
      ),
    );
  }
}

/// A slider over sparse stops, paired with the reset button that puts it
/// back on [inherited]. The sibling of [ResettableDropdown]:
/// a count whose steps are not every number (five waves, ten, twenty) reads
/// better as a slider whose snaps the value to, and null means "inherit what
/// the next level up decides", named in the tooltip the same way.
///
/// The stops are the slider's own: a value no stop carries — whatever a file
/// left there — reads as the stop nearest it, so the slider never asserts.
class ResettableSlider extends StatelessWidget {
  const ResettableSlider({
    super.key,
    required this.label,
    required this.value,
    required this.stops,
    required this.onChanged,
    required this.inherited,
  });

  final String label;

  /// What the setting currently holds; null names [inherited], which the
  /// slider then shows and the reset restores.
  final int? value;

  /// The slider's stops, in the order they sit on the track.
  final List<int> stops;
  final int inherited;
  final ValueChanged<int?> onChanged;

  /// The stop nearest [value], where a stored value reads as.
  static int _index(List<int> stops, int value) {
    var best = 0;
    for (var i = 1; i < stops.length; i++) {
      if ((value - stops[i]).abs() < (value - stops[best]).abs()) {
        best = i;
      }
    }
    return best;
  }

  static int _snap(List<int> stops, int value) => stops[_index(stops, value)];

  @override
  Widget build(BuildContext context) {
    final shown = value ?? inherited;
    return LabelledField(
      label: label,
      child: ResettableField(
        onReset: value == null ? null : () => onChanged(null),
        resetLabel: "the default (${_snap(stops, inherited)})",
        child: Slider(
          value: _index(stops, shown).toDouble(),
          min: 0,
          max: (stops.length - 1).toDouble(),
          divisions: stops.length - 1,
          label: "${_snap(stops, shown)}",
          onChanged: (position) => onChanged(stops[position.round()]),
        ),
      ),
    );
  }
}
