import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/file_picker.dart";
import "package:entoli_core/view/chat/widgets/code_block.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/busy.dart";

import "../../app/byte_repair.dart";
import "../../core/l10n/translation.dart";
import "../../data/local/byte_repair_store.dart";
import "../../providers.dart";
import "../widgets/destructive_button.dart";
import "../widgets/live_log.dart";
import "../widgets/section_header.dart";
import "../widgets/settings_warning_banner.dart";
import "settings_category.dart";
import "settings_part_page.dart";

/// Settings > Byte Repair: whether the configured terminal env can run its
/// tooling, the command to run first where one is wanted, the setup and
/// import buttons, the tools found, and the delete.
///
/// Where the env cannot run it, the store's banner says so and the buttons
/// are hidden, since they could only report their own refusal; the delete
/// stays, the data being real wherever the tooling is not.
class ByteRepairSettings extends SettingsCategoryPage {
  const ByteRepairSettings({super.key});

  @override
  SettingsCategory get category => SettingsCategory.byteRepair;

  @override
  List<SettingsSection> get sections => const [
    SettingsSection("byteRepair.tooling", _ToolingSection()),
  ];
}

class _ToolingSection extends ConsumerWidget {
  const _ToolingSection();

  Future<void> _import(BuildContext context, WidgetRef ref) async {
    final file = await ref
        .read(filePickerProvider)
        .file(types: FileTypes(label: context.tr.settings.esbmcBinary));
    if (file == null) return;
    await ref.read(byteRepairRunProvider.notifier).importEsbmc(file);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tr = context.tr;
    final theme = Theme.of(context);
    final store = ref.watch(byteRepairStoreProvider);
    final run = ref.watch(byteRepairRunProvider);
    final runner = ref.read(byteRepairRunProvider.notifier);
    final blocked = store.capabilityBanner;
    final error = run.error;
    // Stretched, as the list it was drawn in did, so the code block and the
    // log keep the page's width.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          tr.settings.byteRepair,
          description: tr.settings.installsEsbmcAndSupportingTooling,
        ),
        if (blocked != null)
          SettingsWarningBanner(
            icon: Icons.warning_amber_rounded,
            color: theme.colorScheme.error,
            text: blocked.said(tr),
          )
        else ...[
          if (store.setupNotice case final notice?)
            SettingsWarningBanner(
              icon: Icons.info_outline,
              color: theme.colorScheme.onSurfaceVariant,
              text: notice.said(tr),
            ),
          // What only the user can install, as a reply's code block so it
          // carries the same copy button.
          if (store.prerequisite case (:final why, :final command)) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(why.said(tr), style: theme.textTheme.bodySmall),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: DecoratedBox(
                decoration: codeBlockDecoration(theme),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: CodeBlock(code: command, language: "bash"),
                ),
              ),
            ),
          ],
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: run.running ? null : runner.setUp,
                  icon: run.running
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.download_outlined),
                  label: Text(tr.settings.runSetup),
                ),
                OutlinedButton.icon(
                  onPressed: run.running
                      ? null
                      : () => guarded(context, () => _import(context, ref)),
                  icon: const Icon(Icons.file_upload_outlined),
                  label: Text(tr.settings.importEsbmc),
                ),
              ],
            ),
          ),
          if (run.running) ...[
            const SizedBox(height: 8),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: LinearProgressIndicator(),
            ),
          ],
          const SizedBox(height: 16),
          const _ToolStatusList(),
        ],
        if (error != null) ...[
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              error,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ),
        ],
        const SizedBox(height: 8),
        DestructiveButton(
          icon: Icons.delete_outline,
          label: tr.settings.deleteByteRepairData,
          confirmTitle: tr.settings.deleteByteRepairEnvironment,
          confirmMessage: store.deleteConfirmMessage(tr),
          onConfirmed: runner.delete,
          enabled: !run.running,
        ),
        // Setup's and the delete's alike, so it is outside the branch that
        // hides the setup buttons.
        LogPanel(runner.log),
      ],
    );
  }
}

/// Each tool and the version found, "Not installed" where none was — a probe
/// that failed outright included — and "Checking…" while the probe runs, in
/// the rows' own place rather than a spinner the list would stretch.
class _ToolStatusList extends ConsumerWidget {
  const _ToolStatusList();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final versions = ref.watch(byteRepairToolVersionsProvider);
    final theme = Theme.of(context);
    final checking = versions.isLoading;
    final found = versions.asData?.value ?? const <String, String?>{};
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final tool in ByteRepairStore.tools.keys)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                children: [
                  SizedBox(
                    width: 72,
                    child: Text(tool, style: theme.textTheme.bodySmall),
                  ),
                  Expanded(
                    child: Text(
                      checking
                          ? context.tr.settings.checking
                          : found[tool] ?? context.tr.settings.notInstalled,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: checking || found[tool] != null
                            ? theme.colorScheme.onSurfaceVariant
                            : theme.colorScheme.error,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
