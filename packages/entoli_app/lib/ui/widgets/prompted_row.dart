import "package:flutter/material.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/busy.dart";
import "package:entoli_core/view/widgets/dialogs.dart";

import "enabled_rows.dart";
import "resettable_field.dart";

/// A value set by typing it into a prompt, under its caption; [captioned] off
/// leaves the caption to a group the row is part of.
class PromptedRow extends StatelessWidget {
  const PromptedRow({
    super.key,
    required this.label,
    required this.shown,
    required this.initial,
    required this.onSaved,
    this.subtitle,
    this.hint,
    this.helper,
    this.minLines = 1,
    this.maxLines = 1,
    this.allowBlank = false,
    this.reset,
    this.trailing,
    this.captioned = true,
  });

  final String label;
  final String shown;
  final String? subtitle;

  /// What the prompt opens holding.
  final String initial;
  final String? hint;
  final String? helper;
  final int minLines;
  final int maxLines;
  final bool allowBlank;
  final Future<void> Function(String text) onSaved;
  final Reset? reset;
  final Widget? trailing;
  final bool captioned;

  @override
  Widget build(BuildContext context) {
    final enabled = EnabledRows.of(context);
    final row = ResettableField(
      reset: reset,
      child: ListTile(
        enabled: enabled,
        title: Text(shown),
        subtitle: subtitle == null ? null : Text(subtitle!),
        trailing: trailing,
        onTap: !enabled
            ? null
            : () async {
                final text = await promptForText(
                  context,
                  title: label,
                  initial: initial,
                  hint: hint,
                  helper: helper,
                  minLines: minLines,
                  maxLines: maxLines,
                  confirmLabel: context.tr.common.save,
                  allowBlank: allowBlank,
                );
                if (text == null || !context.mounted) return;
                await guarded(context, () => onSaved(text));
              },
      ),
    );
    return captioned ? LabelledField(label: label, child: row) : row;
  }
}
