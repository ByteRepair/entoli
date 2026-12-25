import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/formatting.dart" show formatSize;
import "package:entoli_core/transcript/reader.dart" show SettingReader;
import "package:entoli_core/view/widgets/busy.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/dialogs.dart";

import "../../app/backup_actions.dart";
import "../../app/import/import_sources.dart" show importOfferedProvider;
import "../../app/settings/scope.dart" show AppAddress;
import "../../core/l10n/translation.dart";
import "../../data/backup.dart" show Backup, BackupFormatException;
import "../widgets/add_button_row.dart";
import "../widgets/live_log.dart";
import "../widgets/section_header.dart";
import "import_page.dart";
import "scoped.dart";
import "settings_category.dart";
import "settings_part_page.dart";

/// Settings > Data: importing from the other agent tools on this computer, and
/// everything as one file, out and back in, the work [BackupBusy]'s.
class DataSettings extends SettingsCategoryPage {
  const DataSettings({super.key});

  @override
  SettingsCategory get category => SettingsCategory.data;

  @override
  List<SettingsSection> get sections => const [
    _DesktopSection("data.import", _ImportSection()),
    SettingsSection("data.backup", _BackupSection()),
  ];
}

/// A section only a desktop has, hidden on the phones by [SupportedFilter].
class _DesktopSection extends SettingsSection {
  const _DesktopSection(super.id, super.child);

  @override
  bool supported(SettingReader reader) => reader.watch(importOfferedProvider);
}

class _ImportSection extends ConsumerWidget {
  const _ImportSection();

  Future<void> _open(BuildContext context) => Navigator.of(
    context,
  ).push(MaterialPageRoute<bool>(builder: (_) => const ImportPage()));

  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SectionHeader(
        context.tr.devices.importFromOtherTools,
        description: context.tr.devices.importFromOtherToolsDescription,
      ),
      AddButtonRow(
        child: Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            icon: const Icon(Icons.download_for_offline_outlined),
            label: Text(context.tr.devices.importFromOtherTools),
            onPressed: () => guarded(context, () => _open(context)),
          ),
        ),
      ),
    ],
  );
}

class _BackupSection extends ConsumerWidget {
  const _BackupSection();

  Future<void> _export(BuildContext context, WidgetRef ref) async {
    final size = await ref
        .read(backupBusyProvider.notifier)
        .run(() => ref.read(backupBusyProvider.notifier).export());
    if (size != null && context.mounted) {
      notify(
        context,
        context.tr.devices.backupWrittenSize(size: formatSize(size)),
      );
    }
  }

  Future<void> _import(BuildContext context, WidgetRef ref) async {
    final backups = ref.read(backupBusyProvider.notifier);
    if (backups.refusal case final refusal?) return say(context, refusal);
    final Backup? picked;
    try {
      picked = await backups.pick();
    } on BackupFormatException catch (e) {
      if (context.mounted) {
        say(context, context.tr.devices.thatFileCannotBeRestored(error: e));
      }
      return;
    }
    final backup = picked;
    if (backup == null || !context.mounted) return;
    final confirmed = await confirm(
      context,
      title: context.tr.devices.restoreThisBackup,
      message: context.tr.devices.backupEverythingHereNowEvery(
        backup: describeBackup(backup, context.tr),
      ),
      confirmLabel: context.tr.devices.restore,
      destructive: true,
    );
    if (!confirmed) return;
    await backups.run(() => backups.restore(backup));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final busy = ref.watch(backupBusyProvider);
    // Stretched, as the list it was drawn in did, so the log keeps the
    // page's width.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          context.tr.devices.backup,
          description: context.tr.devices.everyChatProjectWorkspacePrompt,
        ),
        // The icons the explorer uses for the same two directions: a
        // download leaves the app, an upload arrives in it.
        AddButtonRow(
          child: Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                icon: const Icon(Icons.download),
                label: Text(context.tr.common.export),
                onPressed: busy
                    ? null
                    : () => guarded(context, () => _export(context, ref)),
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.upload_file),
                label: Text(context.tr.common.import),
                onPressed: busy
                    ? null
                    : () => guarded(context, () => _import(context, ref)),
              ),
            ],
          ),
        ),
        BusyBar.showing(busy),
        LogPanel(ref.read(backupBusyProvider.notifier).log),
        ScopedSwitch(
          setting: SettingKeys.backupProviderKeys,
          at: const AppAddress(),
          title: context.tr.devices.includeProviderKeys,
          subtitle: context.tr.devices.exportsCarryTheProvidersApi,
          enabled: !busy,
        ),
        ScopedSwitch(
          setting: SettingKeys.backupMcpSecrets,
          at: const AppAddress(),
          title: context.tr.mcp.includeSecrets,
          subtitle: context.tr.mcp.includeSecretsDescription,
          enabled: !busy,
        ),
      ],
    );
  }
}
