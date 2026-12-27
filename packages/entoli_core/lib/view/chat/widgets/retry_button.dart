import "package:flutter/material.dart";

import "../../translation.dart";

/// The way on from a failed attempt. A reply's Retry and a failed compaction's
/// are the one button, so Retry looks the same wherever it is offered.
class RetryButton extends StatelessWidget {
  const RetryButton({super.key, required this.onRetry});

  /// Null draws it disabled: nothing can be retried now. A row that offers no
  /// Retry at all leaves the button out instead.
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        onPressed: onRetry,
        icon: const Icon(Icons.refresh, size: 16),
        label: Text(context.tr.common.retry),
        style: TextButton.styleFrom(
          foregroundColor: theme.colorScheme.error,
          visualDensity: VisualDensity.compact,
        ),
      ),
    );
  }
}
