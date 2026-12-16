import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/view/translation.dart";
import "package:flutter/material.dart";

import "../../core/l10n/translation.dart";
import "enabled_rows.dart";
import "reset.dart";

export "reset.dart";

/// Label of the option that stores `null`, meaning "inherit whatever the next
/// level up decides" — the app default for a chat, the backend default for the
/// app. Always the first entry in a list of options.
final defaultOptionLabel = Phrase((tr) => tr.common.defaultLabel);

/// Label of the option that stores nothing at all: no provider, no model.
/// Distinct from [defaultOptionLabel], which resolves to something.
final noneOptionLabel = Phrase((tr) => tr.common.none);

/// A field with its reset beside it, the slot kept while there is none.
class ResettableField extends StatelessWidget {
  const ResettableField({super.key, required this.child, required this.reset});

  final Widget child;
  final Reset? reset;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: child),
        const SizedBox(width: 4),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: ResetButton(reset),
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
        Text(
          label,
          style: EnabledRows.of(context)
              ? const TextStyle(fontSize: 12)
              : TextStyle(fontSize: 12, color: Theme.of(context).disabledColor),
        ),
        const SizedBox(height: 4),
        child,
      ],
    ),
  );
}

/// The one switch over a setting: [value] is what it answers, and the
/// reset sits before the switch, apart from it, so a tap meant for one does
/// not land on the other. A tap anywhere else on the row flips it. Under a
/// disabled [EnabledRows] it is drawn off and unflippable whatever is held,
/// as what it turns on is off; the reset stays live.
class ResettableSwitch extends StatelessWidget {
  const ResettableSwitch({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    required this.reset,
    this.subtitle,
    this.enabled = true,
  });

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;
  final Reset? reset;

  /// Whether the switch can be flipped, while something runs; the reset
  /// stays live.
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final live = EnabledRows.of(context);
    final on = live && value;
    final flippable = enabled && live;
    return ListTile(
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle!),
      enabled: flippable,
      onTap: () => onChanged(!on),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ResetButton(reset),
          const SizedBox(width: 8),
          // ListTile does not merge the title into a trailing switch the
          // way SwitchListTile did.
          Semantics(
            label: title,
            child: Switch(value: on, onChanged: flippable ? onChanged : null),
          ),
        ],
      ),
    );
  }
}

/// The one dropdown over a setting. Where [offersUnset], its first entry
/// stores null and names what null resolves to ([inherited]); where not,
/// [standard] is the option that is the default, tagged so in the menu.
class ResettableDropdown<T> extends StatelessWidget {
  const ResettableDropdown({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    required this.reset,
    this.inherited,
    this.offersUnset = true,
    this.standard,
    this.description,
    this.disabled = const {},
    this.trailing,
  });

  final String label;
  final T? value;
  final String? inherited;
  final bool offersUnset;
  final T? standard;
  final String? description;
  final Reset? reset;

  /// In the order they should be offered; the `Default` entry leads them.
  final Map<T, String> options;

  /// Called with null by the `Default` entry.
  final ValueChanged<T?> onChanged;

  /// Options that cannot be selected. The entry is still shown, but greyed
  /// out, so the user knows it exists and what they need to enable it.
  final Set<T> disabled;

  /// What acts on the pick, between the field and its reset.
  final Widget? trailing;

  static Widget _beside(Widget? trailing, Widget field) => trailing == null
      ? field
      : Row(
          children: [
            Expanded(child: field),
            trailing,
          ],
        );

  String _unsetLabel(Translations tr) => switch (inherited) {
    null => defaultOptionLabel.said(tr),
    final inherited => tr.settings.defaultInherited(inherited: inherited),
  };

  @override
  Widget build(BuildContext context) {
    // The field shows the plain label; only the open menu tags the default.
    final shown = [if (offersUnset) _unsetLabel(context.tr), ...options.values];
    return LabelledField(
      label: label,
      child: ResettableField(
        reset: reset,
        child: _beside(
          trailing,
          DropdownButtonFormField<T?>(
            key: ValueKey(value),
            initialValue: value,
            isExpanded: true,
            decoration: InputDecoration(
              helperText: description,
              helperMaxLines: 3,
            ),
            selectedItemBuilder: (_) => [
              for (final text in shown)
                Text(text, overflow: TextOverflow.ellipsis),
            ],
            items: [
              if (offersUnset)
                DropdownMenuItem<T?>(
                  value: null,
                  child: Text(_unsetLabel(context.tr)),
                ),
              for (final MapEntry(key: option, value: text) in options.entries)
                DropdownMenuItem<T?>(
                  value: option,
                  enabled: !disabled.contains(option),
                  child: Text(
                    !offersUnset && option == standard
                        ? context.tr.settings.optionDefault(option: text)
                        : text,
                  ),
                ),
            ],
            onChanged: !EnabledRows.of(context)
                ? null
                : (picked) {
                    if (offersUnset || picked != null) onChanged(picked);
                  },
          ),
        ),
      ),
    );
  }
}

/// A slider over sparse stops with its reset: a count whose steps are not
/// every number (five waves, ten, twenty) reads better as a slider whose
/// thumb snaps to them. A [value] no stop carries — whatever a file left
/// there — reads as the stop nearest it, so the slider never asserts.
class ResettableSlider extends StatelessWidget {
  const ResettableSlider({
    super.key,
    required this.label,
    required this.value,
    required this.stops,
    required this.onChanged,
    required this.reset,
  });

  final String label;
  final int value;

  /// The slider's stops, in the order they sit on the track.
  final List<int> stops;
  final ValueChanged<int> onChanged;
  final Reset? reset;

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

  /// The stop [value] reads as.
  static int snap(List<int> stops, int value) => stops[_index(stops, value)];

  @override
  Widget build(BuildContext context) {
    return LabelledField(
      label: label,
      child: ResettableField(
        reset: reset,
        child: Slider(
          value: _index(stops, value).toDouble(),
          min: 0,
          max: (stops.length - 1).toDouble(),
          divisions: stops.length - 1,
          label: "${snap(stops, value)}",
          onChanged: EnabledRows.of(context)
              ? (position) => onChanged(stops[position.round()])
              : null,
        ),
      ),
    );
  }
}
