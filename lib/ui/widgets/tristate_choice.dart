import "package:flutter/material.dart";
import "package:entoli_core/model/tristate.dart";

import "enabled_rows.dart";
import "resettable_field.dart";
import "section_header.dart";

/// A setting with an answer either way or none, as three segments over a line
/// saying what the one picked does.
class TristateChoice extends StatelessWidget {
  const TristateChoice({
    super.key,
    required this.label,
    required this.value,
    required this.unset,
    this.on = "On",
    required this.note,
    required this.onChanged,
  });

  final String label;
  final Tristate value;

  /// What [Tristate.inherit] and [Tristate.on] read as.
  final String unset;
  final String on;

  /// What it does as it stands.
  final String note;
  final void Function(Tristate value) onChanged;

  @override
  Widget build(BuildContext context) {
    return LabelledField(
      label: label,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ResettableField(
            reset: value == Tristate.inherit
                ? null
                : Reset(
                    title: label,
                    to: NamedTarget(unset),
                    restore: () => onChanged(Tristate.inherit),
                    undo: () => onChanged(value),
                  ),
            child: SegmentedButton<Tristate>(
              segments: [
                const ButtonSegment(value: Tristate.off, label: Text("Off")),
                ButtonSegment(
                  value: Tristate.inherit,
                  label: Text(unset),
                  tooltip: unset == "Default" ? null : "Default",
                ),
                ButtonSegment(value: Tristate.on, label: Text(on)),
              ],
              selected: {value},
              onSelectionChanged: EnabledRows.of(context)
                  ? (picked) => onChanged(picked.first)
                  : null,
            ),
          ),
          Footnote(note, padding: const EdgeInsets.only(top: 8)),
        ],
      ),
    );
  }
}
