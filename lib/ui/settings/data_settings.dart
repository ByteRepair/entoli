import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/formatting.dart" show formatSize;
import "package:entoli_core/view/widgets/busy.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/dialogs.dart";

import "../../app/backup_actions.dart";
import "../../app/settings/scope.dart" show AppAddress;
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
        context.tr("Backup written — {size}.", {"size": formatSize(size)}),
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
          context.tr("That file cannot be restored: {error}.", {"error": e}),
        );
      }
      return;
    }
    final backup = picked;
    if (backup == null || !context.mounted) return;
    final confirmed = await confirm(
      context,
      title: context.tr("Restore this backup?"),
      message: context.tr(
        "{backup}\n\nEverything here now — every chat, project, workspace "
        "and setting — is replaced by what is in it, and Entoli starts again "
        "on what was restored.",
        {"backup": describeBackup(backup, context.tr)},
      ),
      confirmLabel: context.tr("Restore"),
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
          context.tr("Backup"),
          description: context.tr(
            "Every chat, project, workspace, prompt and setting as "
            "one zip. Restoring one replaces what is here.",
          ),
        ),
        // The icons the explorer uses for the same two directions: a
        // download leaves the app, an upload arrives in it.
        AddButtonRow(
          child: Row(
            spacing: 12,
            children: [
              FilledButton.icon(
                icon: const Icon(Icons.download),
                label: Text(context.tr("Export")),
                onPressed: busy
                    ? null
                    : () => guarded(context, () => _export(context, ref)),
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.upload_file),
                label: Text(context.tr("Import")),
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
          title: context.tr("Include provider keys"),
          subtitle: context.tr(
            "Exports carry the providers' API keys, so a restore on another "
            "device needs none typed again. Anyone holding the file can use "
            "them.",
          ),
          enabled: !busy,
        ),
      ],
    );
  }
}
