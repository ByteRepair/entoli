import "package:entoli_core/view/translation.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../app/cephalon/cephalon_seat.dart";
import "../../core/l10n/translation.dart";

/// Why the last Cephalon session stopped, on a line over the composer. One that
/// runs takes the whole window, so there is nothing else to say here.
class CephalonHint extends ConsumerWidget {
  const CephalonHint({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(cephalonSeatProvider)?.state;
    if (state?.status != CephalonStatus.failed) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 4, 12, 0),
      child: Row(
        children: [
          Expanded(
            child: Text(
              state?.error ?? context.tr.chat.cephalonStopped,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ),
          IconButton(
            onPressed: ref.read(cephalonSeatProvider.notifier).close,
            icon: const Icon(Icons.close, size: 16),
            tooltip: context.tr.common.close,
          ),
        ],
      ),
    );
  }
}
