import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/transcript/reader.dart" show WidgetReader;

import "../../app/model_picker.dart" show ModelField;
import "../../app/settings/model_roles.dart" show ModelSlot;
import "enabled_rows.dart";
import "model_catalog_page.dart";
import "resettable_field.dart";
export "model_catalog_page.dart" show ModelRole;

/// One model out of every configured provider, or the null entry above them,
/// picked on the [ModelCatalogPage] the field opens.
///
/// What it holds is spelled by the stored [ModelChoice]:
///
/// - **Nothing** — what [standsFor] answers: Automatic at the app's level, or
///   the level above's pick.
/// - **Off** — [modelOff], offered where [offLabel] names it.
/// - **Default** — `(providerId, null)`: the provider's recommended model,
///   resolved at turn time so a preset's default can change without anything
///   stored. One entry per provider, named `<provider> - Default (<model>)`
///   so it is obvious what picking it means.
/// - **Specific** — both halves set: one model.
///
/// Reset goes back to nothing. [slot] is the setting it picks for: its job
/// decides what the catalog offers, and its suggestion what a provider's
/// Default entry comes to.
class ModelPicker extends ConsumerWidget {
  const ModelPicker({
    super.key,
    required this.choice,
    required this.onChanged,
    required this.standsFor,
    required this.slot,
    this.offLabel,
    this.helperOffText,
    this.title,
  });

  final ModelChoice choice;
  final ValueChanged<ModelChoice> onChanged;

  final ModelChoice standsFor;

  /// What turning it off is called: "None" where nothing is left to answer,
  /// "Off" where a feature is optional. Null where it inherits.
  final String? offLabel;

  final ModelSlot slot;

  /// Shown under the field while nothing answers it, saying what the feature
  /// this picker serves does then.
  final String? helperOffText;

  /// The setting's name, for the reset's notice.
  final String? title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final field = ModelField.watch(
      WidgetReader(ref),
      choice: choice,
      slot: slot,
      standsFor: standsFor,
      offLabel: offLabel,
    );
    final unset = choice == noModel;
    final enabled = EnabledRows.of(context);
    return ResettableField(
      reset: unset
          ? null
          : Reset(
              title: title,
              to: NamedTarget(field.nullEntry),
              restore: () => onChanged(noModel),
              undo: () => onChanged(choice),
            ),
      child: InkWell(
        borderRadius: BorderRadius.circular(4),
        onTap: !enabled
            ? null
            : () async {
                final picked = await Navigator.of(context).push<ModelChoice>(
                  MaterialPageRoute(
                    builder: (_) => ModelCatalogPage(
                      choice: choice,
                      nullEntry: field.nullEntry,
                      offLabel: offLabel,
                      slot: slot,
                    ),
                  ),
                );
                if (picked != null) onChanged(picked);
              },
        child: InputDecorator(
          decoration: InputDecoration(
            enabled: enabled,
            helperText: unset || choice == modelOff
                ? field.using ?? helperOffText
                : null,
            helperMaxLines: 3,
            suffixIcon: const Icon(Icons.chevron_right),
          ),
          child: Text(
            field.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    );
  }
}
