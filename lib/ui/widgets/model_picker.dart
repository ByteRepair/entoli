import "package:collection/collection.dart";
import "package:entoli_core/model/l10n/phrases.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/transcript/reader.dart" show WidgetReader;
import "package:entoli_core/view/translation.dart";

import "../../core/l10n/phrases.dart";
import "../../providers.dart";
import "../../app/model_picker.dart" show ModelField;
import "enabled_rows.dart";
import "model_catalog_page.dart";
import "resettable_field.dart";
export "model_catalog_page.dart" show ModelRole;

/// One model out of every configured provider, or the null entry above them,
/// picked on the [ModelCatalogPage] the field opens.
///
/// Three states, spelled by the stored [ModelChoice]:
///
/// - **None/Off** — `(null, null)`: no provider, or the feature explicitly
///   off. [nullLabel] names what that means on the field this picker serves.
/// - **Default** — `(providerId, null)`: the provider's recommended model,
///   resolved at turn time so a preset's default can change without anything
///   stored. One entry per provider, named `<provider> - Default (<model>)`
///   so it is obvious what picking it means.
/// - **Specific** — both halves set: one model, as before.
///
/// [defaultOf] says which provider field the Default entries resolve to — the
/// chat default for the LLM field, the light one for title, memory and
/// classifier. [inherited] is what the null entry resolves to at the level
/// above (the chat override's "Default (app default)"); where it is null the
/// null entry is what [nullLabel] says and resolves to nothing. [inherits]
/// says a level above exists, so reset goes back to it. [role] is what the
/// model is for, which decides what the catalog offers.
class ModelPicker extends ConsumerWidget {
  const ModelPicker({
    super.key,
    required this.choice,
    required this.onChanged,
    required this.nullLabel,
    this.defaultOf = LlmProviderConfig.chatDefaultOf,
    this.inherited,
    this.inherits = false,
    this.helperOffText,
    this.role = ModelRole.agent,
    this.resetTo,
    this.title,
  });

  final ModelChoice choice;
  final ValueChanged<ModelChoice> onChanged;

  /// What the entry storing nothing is called. "None" where nothing exists,
  /// "Off" where a feature is optional, "Default" where it inherits.
  final String nullLabel;

  /// Which provider field the Default entries resolve to — the chat default
  /// for the LLM field, the light one for title, memory and classifier.
  final String? Function(LlmProviderConfig) defaultOf;

  final ModelChoice? inherited;

  /// Whether storing nothing here inherits a level above, which is then
  /// where reset goes.
  final bool inherits;

  /// Shown under the field while the null entry is picked, saying what the
  /// feature this picker serves does with nothing chosen. The optional
  /// pickers' "Off, ..." lines.
  final String? helperOffText;

  final ModelRole role;

  /// What the reset writes in place of its usual target: an advanced role's
  /// own default, which may be the device's model.
  final ModelChoice Function()? resetTo;

  /// The setting's name, for the reset's notice.
  final String? title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final providers = ref.watch(
      appSettingsProvider.select((s) => s.llmProviders),
    );
    final field = ModelField.watch(
      WidgetReader(ref),
      choice: choice,
      role: role,
      nullLabel: nullLabel,
      defaultOf: defaultOf,
      inherited: inherited,
    );
    final none = choice.providerId == null && choice.modelId == null;
    final enabled = EnabledRows.of(context);
    // Back to the level above where there is one, else the first provider's
    // Default, else nothing.
    final ({String label, ModelChoice Function() target}) reset =
        switch (resetTo) {
          final to? => (
            label: context.tr(CommonPhrase.defaultLabel),
            target: to,
          ),
          _ when inherits => (label: field.nullEntry, target: () => _nothing),
          _ => switch (_defaultEntry(providers, defaultOf)) {
            final entry? => (
              label: context.tr(ModelsPhrase.providerDefaultModel, {
                "provider": entry.displayName,
                "model": defaultOf(entry),
              }),
              target: () => (providerId: entry.id, modelId: null),
            ),
            null => (label: field.nullEntry, target: () => _nothing),
          },
        };
    final target = reset.target();
    return ResettableField(
      reset: choice == target
          ? null
          : Reset(
              title: title,
              to: NamedTarget(reset.label),
              restore: () => onChanged(target),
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
                      defaultOf: defaultOf,
                      role: role,
                    ),
                  ),
                );
                if (picked != null) onChanged(picked);
              },
        child: InputDecorator(
          decoration: InputDecoration(
            enabled: enabled,
            helperText: none ? helperOffText ?? field.using : null,
            helperMaxLines: 3,
            errorText: field.error,
            errorMaxLines: 2,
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

const ModelChoice _nothing = (providerId: null, modelId: null);

/// The first provider whose Default entry the catalog shows, or null when
/// none of them names one. Reset anchors here rather than on the first
/// provider, since only providers naming one have an entry to land on.
LlmProviderConfig? _defaultEntry(
  List<LlmProviderConfig> providers,
  String? Function(LlmProviderConfig) defaultOf,
) => providers.firstWhereOrNull((p) => defaultOf(p) != null);
