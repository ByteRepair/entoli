import "package:entoli_core/model/l10n/phrases.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/formatting.dart" show formatSize;
import "package:entoli_core/view/widgets/busy.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/dialogs.dart";

import "../../app/backup_actions.dart";
import "../../app/settings/scope.dart" show AppAddress;
import "../../core/l10n/phrases.dart";
import "../../data/backup.dart" show Backup, BackupFormatException;
import "../widgets/add_button_row.dart";
import "../widgets/live_log.dart";
import "../widgets/section_header.dart";
import "scoped.dart";

/// Settings > Data: everything as one file, out and back in. The work is
/// [BackupBusy]'s; this is the two buttons and the confirm between picking a
/// backup and restoring it.
class DataSettings extends ConsumerWidget {
  const DataSettings({super.key});

  Future<void> _export(BuildContext context, WidgetRef ref) async {
    final size = await ref
        .read(backupBusyProvider.notifier)
        .run(() => ref.read(backupBusyProvider.notifier).export());
    if (size != null && context.mounted) {
      notify(
        context,
        context.tr(DevicesPhrase.backupWrittenSize, {"size": formatSize(size)}),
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
        say(
          context,
          context.tr(DevicesPhrase.thatFileCannotBeRestored, {"error": e}),
        );
      }
      return;
    }
    final backup = picked;
    if (backup == null || !context.mounted) return;
    final confirmed = await confirm(
      context,
      title: context.tr(DevicesPhrase.restoreThisBackup),
      message: context.tr(DevicesPhrase.backupEverythingHereNowEvery, {
        "backup": describeBackup(backup, context.tr),
      }),
      confirmLabel: context.tr(DevicesPhrase.restore),
      destructive: true,
    );
    if (!confirmed) return;
    await backups.run(() => backups.restore(backup));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final busy = ref.watch(backupBusyProvider);
    return ListView(
      children: [
        SectionHeader(
          context.tr(DevicesPhrase.backup),
          description: context.tr(
            DevicesPhrase.everyChatProjectWorkspacePrompt,
          ),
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
                label: Text(context.tr(CommonPhrase.export)),
                onPressed: busy
                    ? null
                    : () => guarded(context, () => _export(context, ref)),
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.upload_file),
                label: Text(context.tr(CommonPhrase.import)),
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
          title: context.tr(DevicesPhrase.includeProviderKeys),
          subtitle: context.tr(DevicesPhrase.exportsCarryTheProvidersApi),
          enabled: !busy,
        ),
      ],
    );
  }
}
