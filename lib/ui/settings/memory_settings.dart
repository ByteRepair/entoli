import "package:entoli_core/model/l10n/phrases.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/busy.dart";
import "package:entoli_core/view/widgets/dialogs.dart";

import "../../app/model_role.dart";
import "../../app/settings/advanced.dart";
import "../../app/settings/model_roles.dart" show memoryRole;
import "../../app/settings/scope.dart";
import "../../core/l10n/phrases.dart";
import "../widgets/editable_row.dart";
import "../widgets/enabled_rows.dart";
import "../widgets/section_header.dart";
import "advanced_row.dart";
import "scoped.dart";

const _app = AppAddress();

/// Settings > Memory: the two things the agent carries between
/// conversations, the files the user writes (instructions) and the ones it
/// writes (memories).
class MemorySettings extends StatelessWidget {
  const MemorySettings({super.key});

  @override
  Widget build(BuildContext context) =>
      ListView(children: const [_InstructionsSection(), _AutoMemorySection()]);
}

/// Every row of [_InstructionsSection], all of them advanced.
const _instructionValues = [
  AdvancedSetting(SettingKeys.instructionImports),
  AdvancedSetting(SettingKeys.nestedInstructions),
  AdvancedSetting(SettingKeys.instructionExcludes),
];

/// The sub-gates of an AGENTS.md that is read: the imports it follows, the
/// nested ones a read pulls in, and the patterns that keep a file out.
class _InstructionsSection extends ConsumerWidget {
  const _InstructionsSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scope = scopeOf(ref, _app);
    final excludes = scope.resolve(SettingKeys.instructionExcludes)!;
    Future<void> setExcludes(List<String> patterns) => guarded(
      context,
      () => scope.write(SettingKeys.instructionExcludes, patterns),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AdvancedHeader(
          values: _instructionValues,
          at: _app,
          child: SectionHeader(
            context.tr(TranscriptPhrase.instructions),
            description: context.tr(SettingsPhrase.theAgentsMdFilesAre),
          ),
        ),
        ScopedSwitch(
          setting: SettingKeys.instructionImports,
          at: _app,
          title: context.tr(SettingsPhrase.followFileImports),
          subtitle: context.tr(SettingsPhrase.anPathInsideAnAgents),
        ),
        ScopedSwitch(
          setting: SettingKeys.nestedInstructions,
          at: _app,
          title: context.tr(SettingsPhrase.nestedAgentsMd),
          subtitle: context.tr(SettingsPhrase.readingAFilePullsIn),
        ),
        AdvancedRow(
          title: context.tr(SettingsPhrase.excludedFiles),
          values: const [AdvancedSetting(SettingKeys.instructionExcludes)],
          at: _app,
          ownReset: true,
          child: EditableRow(
            title: context.tr(SettingsPhrase.excludedFiles),
            subtitle: excludes.isEmpty
                ? context.tr(CommonPhrase.none)
                : excludes.join("\n"),
            removeLabel: context.tr(SettingsPhrase.clearExclusions),
            onTap: () async {
              final text = await promptForText(
                context,
                title: context.tr(SettingsPhrase.excludedFiles),
                initial: excludes.join("\n"),
                confirmLabel: context.tr(CommonPhrase.save),
                hint: context.tr(SettingsPhrase.oneGlobPerLineSpans),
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
        ),
        const AdvancedHeader(
          values: _instructionValues,
          at: _app,
          child: Divider(),
        ),
      ],
    );
  }
}

/// The master gate, and its three sub-gates and the background model that
/// writes memories, drawn disabled while it is off.
class _AutoMemorySection extends ConsumerWidget {
  const _AutoMemorySection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = scopeOf(ref, _app).resolve(SettingKeys.autoMemory)!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(
          context.tr(SettingsPhrase.autoMemory),
          description: context.tr(SettingsPhrase.aPerProjectStoreOf),
        ),
        ScopedSwitch(
          setting: SettingKeys.autoMemory,
          at: _app,
          title: context.tr(SettingsPhrase.keepMemories),
          subtitle: context.tr(SettingsPhrase.offTheAgentKeepsNo),
        ),
        EnabledRows(
          enabled: on,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ScopedSwitch(
                setting: SettingKeys.memoryRecall,
                at: _app,
                title: context.tr(SettingsPhrase.recallRelevantMemories),
                subtitle: context.tr(SettingsPhrase.eachTurnIsOfferedThe),
              ),
              ScopedSwitch(
                setting: SettingKeys.memoryExtraction,
                at: _app,
                title: context.tr(SettingsPhrase.writeMemoriesAfterATurn),
                subtitle: context.tr(SettingsPhrase.aBackgroundModelKeepsThe),
              ),
              ScopedSwitch(
                setting: SettingKeys.memoryAgentTool,
                at: _app,
                title: context.tr(SettingsPhrase.memoryTools),
                subtitle: context.tr(SettingsPhrase.theAgentCanSaveA),
              ),
              ScopedModel(
                keys: memoryRole,
                at: _app,
                title: context.tr(SettingsPhrase.memoryLlm),
                nullLabel: context.tr(CommonPhrase.off),
                defaultOf: LlmProviderConfig.lightDefaultOf,
                role: ModelRole.text,
                description: context.tr(SettingsPhrase.whatWritesMemoriesInThe),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
