import "package:entoli_core/model/l10n/phrases.dart";
import "package:flutter/material.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/busy.dart";
import "package:entoli_core/view/widgets/dialogs.dart";

/// What a confirmation says, read when pressed: a null `confirmLabel` is
/// nothing to confirm, the dialog left with only its dismissal.
typedef ConfirmWords = ({String message, String? confirmLabel});

/// A danger-colored filled button that asks for confirmation before running
/// [onConfirmed]. Used by the chat, project, and "delete all" settings entries
/// so the styling and confirmation flow are not reimplemented per page.
class DestructiveButton extends StatelessWidget {
  const DestructiveButton({
    super.key,
    required this.icon,
    required this.label,
    required this.confirmTitle,
    required this.confirmMessage,
    this.confirmOf,
    this.confirmLabel,
    required this.onConfirmed,
    this.enabled = true,
  });

  final IconData icon;
  final String label;
  final String confirmTitle;
  final String confirmMessage;

  /// In place of [confirmMessage] and [confirmLabel], asked for when
  /// pressed: a count read then rather than when the button was drawn.
  final Future<ConfirmWords> Function()? confirmOf;
  final String? confirmLabel;
  final Future<void> Function() onConfirmed;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: FilledButton.icon(
        icon: Icon(icon),
        label: Text(label),
        style: FilledButton.styleFrom(
          backgroundColor: Theme.of(context).colorScheme.errorContainer,
          foregroundColor: Theme.of(context).colorScheme.onErrorContainer,
        ),
        onPressed: !enabled
            ? null
            : () async {
                ConfirmWords words = (
                  message: confirmMessage,
                  confirmLabel: confirmLabel ?? context.tr(CommonPhrase.delete),
                );
                try {
                  words = await confirmOf?.call() ?? words;
                } catch (e) {
                  // The plain wording still asks; only the count is lost.
                  logFailure("ui", "could not word a confirmation", e);
                }
                if (!context.mounted) return;
                final confirmed = await confirm(
                  context,
                  title: confirmTitle,
                  message: words.message,
                  confirmLabel: words.confirmLabel,
                  destructive: true,
                );
                if (!confirmed) return;
                if (context.mounted) await guarded(context, onConfirmed);
              },
      ),
    );
  }
}
