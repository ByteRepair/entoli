import "package:flutter/material.dart";

/// The spinner with what it waits for beside it: a turn's before its reply
/// says anything, and the room's where no turn runs.
class StatusSpinner extends StatelessWidget {
  const StatusSpinner({
    super.key,
    required this.color,
    this.line,
    this.isError = false,
  });

  final Color color;
  final String? line;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final said = line;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2, color: color),
          ),
          if (said != null) ...[
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                said,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: isError ? theme.colorScheme.error : color,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
