import "dart:typed_data";

import "package:flutter/material.dart";
import "package:entoli_core/view/widgets/busy.dart";
import "package:entoli_core/view/widgets/dialogs.dart" show confirm;
import "package:entoli_core/view/widgets/notice.dart";

import "../../app/marketplace/install.dart" show ReplaceQuestion;

/// Install pressed: [replacing], where there is one, asked first, then
/// [install] run with [busy] up, and the page closed saying what landed.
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
      confirmLabel: "Replace",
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

/// The one Install button, dead while [installing] runs and showing the
/// spinner for it: in [InstallBar] under the skill-install preview, and in
/// the marketplace entry's masthead.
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
    label: Text(installing ? "Installing…" : label),
  );
}

/// The bar under an install: an [InstallButton] across the foot of a page.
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

/// A skill package's files beside SKILL.md: the row of icon and name, under
/// the "Files" caption. Shared by the skill view, the skill-install preview
/// and the marketplace's entry preview; [sizeOf] is the optional column
/// after the name, which the skill view passes and the others leave out.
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
        Text("Files", style: theme.textTheme.titleSmall),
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
