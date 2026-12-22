import "dart:typed_data";

import "package:flutter/material.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/busy.dart";
import "package:entoli_core/view/widgets/dialogs.dart" show confirm;
import "package:entoli_core/view/widgets/notice.dart";

import "../../app/marketplace/install.dart" show ReplaceQuestion;
import "../../core/l10n/translation.dart";
import "install_destination.dart";

Future<void> runInstall(
  BuildContext context,
  ValueNotifier<bool> busy, {
  ReplaceQuestion? replacing,
  required Future<String> Function() install,
}) async {
  if (busy.value) return;
  if (replacing != null) {
    final ok = await confirm(
      context,
      title: replacing.title,
      message: replacing.message,
      confirmLabel: context.tr.settings.replace,
    );
    if (!ok || !context.mounted) return;
  }
  await whileBusy(context, busy, () async {
    final said = await install();
    if (!context.mounted) return;
    notify(context, said);
    Navigator.of(context).pop();
  });
}

class InstallButton extends StatelessWidget {
  const InstallButton({
    super.key,
    required this.installing,
    required this.label,
    required this.onPressed,
  });

  final bool installing;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => FilledButton.icon(
    onPressed: installing ? null : onPressed,
    icon: installing
        ? const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : const Icon(Icons.install_desktop),
    label: Text(installing ? context.tr.models.installing : label),
  );
}

class InstallRow extends StatelessWidget {
  const InstallRow({
    super.key,
    required this.installing,
    required this.label,
    required this.onInstall,
    this.destination,
    this.onDestination,
  });

  final ValueNotifier<bool> installing;
  final String label;
  final VoidCallback onInstall;

  /// Null is Global, the default project.
  final String? destination;
  final ValueChanged<String?>? onDestination;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 12,
    runSpacing: 12,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      ValueListenableBuilder(
        valueListenable: installing,
        builder: (context, busy, _) =>
            InstallButton(installing: busy, label: label, onPressed: onInstall),
      ),
      if (onDestination case final onDestination?)
        SizedBox(
          width: 220,
          child: InstallDestination(
            value: destination,
            onChanged: onDestination,
          ),
        ),
    ],
  );
}

class InstallBar extends StatelessWidget {
  const InstallBar({
    super.key,
    required this.installing,
    required this.label,
    required this.onPressed,
  });

  final bool installing;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: InstallButton(
        installing: installing,
        label: label,
        onPressed: onPressed,
      ),
    ),
  );
}

/// A skill package's files beside SKILL.md.
class PackageFileList extends StatelessWidget {
  const PackageFileList({super.key, required this.entries, this.sizeOf});

  final List<(String, Uint8List)> entries;
  final String Function(int bytes)? sizeOf;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(context.tr.view.files, style: theme.textTheme.titleSmall),
        const SizedBox(height: 8),
        for (final (name, bytes) in entries)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                Icon(
                  Icons.insert_drive_file_outlined,
                  size: 18,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Expanded(child: Text(name, style: theme.textTheme.bodyMedium)),
                if (sizeOf != null)
                  Text(sizeOf!(bytes.length), style: theme.textTheme.bodySmall),
              ],
            ),
          ),
      ],
    );
  }
}
