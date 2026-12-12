import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/setting.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/busy.dart";
import "package:entoli_core/view/widgets/dialogs.dart";

import "../../app/model_role.dart";
import "../../app/settings/advanced.dart";
import "../../app/settings/model_roles.dart" show memoryRole;
import "../../app/settings/scope.dart";
import "../../core/l10n/translation.dart";
import "../widgets/editable_row.dart";
import "../widgets/enabled_rows.dart";
import "../widgets/section_header.dart";
import "advanced_row.dart";
import "scoped.dart";
import "settings_category.dart";
import "settings_part_page.dart";

const _app = AppAddress();

/// Settings > Memory: the two things the agent carries between
/// conversations, the files the user writes (instructions) and the ones it
/// writes (memories).
class MemorySettings extends SettingsCategoryPage {
  const MemorySettings({super.key});

  @override
  SettingsCategory get category => SettingsCategory.memory;

  @override
  List<SettingsSection> get sections => const [
    SettingsSection.ofRows(
      "memory.instructions",
      header: _instructionsHeader,
      rows: [_ImportsRow(), _NestedRow(), _ExcludesRow()],
    ),
    SettingsSection("memory.autoMemory", _AutoMemorySection()),
  ];
}

/// The sub-gates of an AGENTS.md that is read: the imports it follows, the
/// nested ones a read pulls in, and the patterns that keep a file out.
Widget _instructionsHeader(BuildContext context) => SectionHeader(
  context.tr.transcript.instructions,
  description: context.tr.settings.theAgentsMdFilesAre,
);

class _ImportsRow extends OneSettingRow<bool> {
  const _ImportsRow();

  @override
  Setting<bool> get setting => SettingKeys.instructionImports;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ScopedSwitch(
    setting: setting,
    at: at,
    title: context.tr.settings.followFileImports,
    subtitle: context.tr.settings.anPathInsideAnAgents,
  );
}

class _NestedRow extends OneSettingRow<bool> {
  const _NestedRow();

  @override
  Setting<bool> get setting => SettingKeys.nestedInstructions;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ScopedSwitch(
    setting: setting,
    at: at,
    title: context.tr.settings.nestedAgentsMd,
    subtitle: context.tr.settings.readingAFilePullsIn,
  );
}

class _ExcludesRow extends SettingsRowWidget {
  const _ExcludesRow();

  @override
  List<AdvancedValue> get values => const [
    AdvancedSetting(SettingKeys.instructionExcludes),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tr = context.tr;
    final scope = scopeOf(ref, _app);
    final excludes = scope.resolve(SettingKeys.instructionExcludes)!;
    Future<void> setExcludes(List<String> patterns) => guarded(
      context,
      () => scope.write(SettingKeys.instructionExcludes, patterns),
    );
    return AdvancedRow(
      title: tr.settings.excludedFiles,
      values: values,
      at: at,
      ownReset: true,
      child: EditableRow(
        title: tr.settings.excludedFiles,
        subtitle: excludes.isEmpty ? tr.common.none : excludes.join("\n"),
        removeLabel: tr.settings.clearExclusions,
        onTap: () async {
          final text = await promptForText(
            context,
            title: tr.settings.excludedFiles,
            initial: excludes.join("\n"),
            confirmLabel: tr.common.save,
            hint: tr.settings.oneGlobPerLineSpans,
            maxLines: 5,
            allowBlank: true,
          );
          if (text == null || !context.mounted) return;
          await setExcludes([
            for (final line in text.split("\n"))
              if (line.trim().isNotEmpty) line.trim(),
          ]);
        },
        onRemove: () => setExcludes(const []),
      ),
    );
  }
}

/// The master gate, and its three sub-gates and the background model that
/// writes memories, drawn disabled while it is off.
class _AutoMemorySection extends ConsumerWidget {
  const _AutoMemorySection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tr = context.tr;
    final on = scopeOf(ref, _app).resolve(SettingKeys.autoMemory)!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(
          tr.settings.autoMemory,
          description: tr.settings.aPerProjectStoreOf,
        ),
        ScopedSwitch(
          setting: SettingKeys.autoMemory,
          at: _app,
          title: tr.settings.keepMemories,
          subtitle: tr.settings.offTheAgentKeepsNo,
        ),
        EnabledRows(
          enabled: on,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ScopedSwitch(
                setting: SettingKeys.memoryRecall,
                at: _app,
                title: tr.settings.recallRelevantMemories,
                subtitle: tr.settings.eachTurnIsOfferedThe,
              ),
              ScopedSwitch(
                setting: SettingKeys.memoryExtraction,
                at: _app,
                title: tr.settings.writeMemoriesAfterATurn,
                subtitle: tr.settings.aBackgroundModelKeepsThe,
              ),
              ScopedSwitch(
                setting: SettingKeys.memoryAgentTool,
                at: _app,
                title: tr.settings.memoryTools,
                subtitle: tr.settings.theAgentCanSaveA,
              ),
              ScopedModel(
                keys: memoryRole,
                at: _app,
                title: tr.settings.memoryLlm,
                nullLabel: tr.common.off,
                defaultOf: LlmProviderConfig.lightDefaultOf,
                role: ModelRole.text,
                description: tr.settings.whatWritesMemoriesInThe,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
