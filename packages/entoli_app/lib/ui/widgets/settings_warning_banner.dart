import "package:flutter/material.dart";

/// A warning strip: an icon beside `bodySmall` text in the given colour, with
/// an optional muted [detail] line under it.
class SettingsWarningBanner extends StatelessWidget {
  const SettingsWarningBanner({
    super.key,
    required this.icon,
    required this.color,
    required this.text,
    this.detail,
    this.padding = const EdgeInsets.fromLTRB(16, 4, 16, 8),
  });

  final IconData icon;
  final Color color;
  final String text;
  final String? detail;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: padding,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  text,
                  style: theme.textTheme.bodySmall?.copyWith(color: color),
                ),
                if (detail case final detail?)
                  Text(
                    detail,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
