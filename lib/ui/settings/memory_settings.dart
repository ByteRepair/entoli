import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/view/widgets/busy.dart";
import "package:entoli_core/view/widgets/dialogs.dart";

import "../../app/model_role.dart";
import "../../app/settings/advanced.dart";
import "../../app/settings/model_roles.dart" show memoryRole;
import "../../app/settings/scope.dart";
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
        const AdvancedHeader(
          values: _instructionValues,
          at: _app,
          child: SectionHeader(
            "Instructions",
            description:
                "The AGENTS.md files are read into every turn: yours, "
                "at the root of the data directory, and the project's, in "
                "its workspace: rules the user wrote down once. The rows "
                "below reach further than those two, or keep one of them out.",
          ),
        ),
        const ScopedSwitch(
          setting: SettingKeys.instructionImports,
          at: _app,
          title: "Follow @file imports",
          subtitle: "An @path inside an AGENTS.md pulls in the file it names.",
        ),
        const ScopedSwitch(
          setting: SettingKeys.nestedInstructions,
          at: _app,
          title: "Nested AGENTS.md",
          subtitle:
              "Reading a file pulls in the AGENTS.md of every directory "
              "above it.",
        ),
        AdvancedRow(
          title: "Excluded files",
          values: const [AdvancedSetting(SettingKeys.instructionExcludes)],
          at: _app,
          ownReset: true,
          child: EditableRow(
            title: "Excluded files",
            subtitle: excludes.isEmpty ? "None" : excludes.join("\n"),
            removeLabel: "Clear exclusions",
            onTap: () async {
              final text = await promptForText(
                context,
                title: "Excluded files",
                initial: excludes.join("\n"),
                confirmLabel: "Save",
                hint:
                    "One glob per line. ** spans directories, * and ? do not; "
                    "a pattern without a / matches a file name.",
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
        const SectionHeader(
          "Auto memory",
          description:
              "A per-project store of short facts the agent reads into "
              "relevant turns and writes from finished ones.",
        ),
        const ScopedSwitch(
          setting: SettingKeys.autoMemory,
          at: _app,
          title: "Keep memories",
          subtitle: "Off, the agent keeps no memories and recalls none.",
        ),
        EnabledRows(
          enabled: on,
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ScopedSwitch(
                setting: SettingKeys.memoryRecall,
                at: _app,
                title: "Recall relevant memories",
                subtitle:
                    "Each turn is offered the memories its prompt is about.",
              ),
              ScopedSwitch(
                setting: SettingKeys.memoryExtraction,
                at: _app,
                title: "Write memories after a turn",
                subtitle:
                    "A background model keeps the facts a finished turn "
                    "leaves behind. Needs a model below.",
              ),
              ScopedSwitch(
                setting: SettingKeys.memoryAgentTool,
                at: _app,
                title: "Memory tools",
                subtitle:
                    "The agent can save a memory it judges worth keeping, and "
                    "search the store while a turn runs.",
              ),
              ScopedModel(
                keys: memoryRole,
                at: _app,
                title: "Memory LLM",
                nullLabel: "Off",
                defaultOf: LlmProviderConfig.lightDefaultOf,
                role: ModelRole.text,
                description:
                    "What writes memories in the background. Off, "
                    "extraction is inert and the store only ever holds what "
                    "the agent or you saved.",
              ),
            ],
          ),
        ),
      ],
    );
  }
}
