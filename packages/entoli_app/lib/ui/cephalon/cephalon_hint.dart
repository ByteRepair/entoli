import "package:entoli_core/view/translation.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../app/cephalon/cephalon_seat.dart";
import "../../core/l10n/translation.dart";
import "shortcut_label.dart";

/// A line over the composer about a Cephalon session: running over another
/// chat, and how to reach its bar; or why the last one stopped.
class CephalonHint extends ConsumerWidget {
  const CephalonHint({super.key, required this.chatId});

  final String? chatId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final seated = ref.watch(cephalonSeatProvider);
    if (seated == null) return const SizedBox.shrink();
    final state = seated.state;
    final theme = Theme.of(context);
    if (state.status == CephalonStatus.failed) {
      return _line(
        theme,
        state.error ?? context.tr.chat.cephalonStopped,
        color: theme.colorScheme.error,
        onClose: ref.read(cephalonSeatProvider.notifier).close,
        closeLabel: context.tr.common.close,
      );
    }
    if (!state.isOn || state.chatId == chatId) return const SizedBox.shrink();
    return _line(
      theme,
      context.tr.chat.cephalonRunning(
        shortcut: shortcutLabel(cephalonShortcut(ref)),
      ),
      color: theme.colorScheme.onSurfaceVariant,
    );
  }

  Widget _line(
    ThemeData theme,
    String text, {
    required Color color,
    VoidCallback? onClose,
    String? closeLabel,
  }) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 4, 12, 0),
    child: Row(
      children: [
        Expanded(
          child: Text(
            text,
            style: theme.textTheme.bodySmall?.copyWith(color: color),
          ),
        ),
        if (onClose != null)
          IconButton(
            onPressed: onClose,
            icon: const Icon(Icons.close, size: 16),
            tooltip: closeLabel,
          ),
      ],
    ),
  );
}
