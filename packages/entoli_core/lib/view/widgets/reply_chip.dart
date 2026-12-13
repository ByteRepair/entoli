import "package:flutter/material.dart";

/// A tappable chip whose label wraps, up to [maxLines], where `ActionChip`
/// holds one line and fades the rest. Material's chip sizes its height from
/// the label measured at the full width and lays it out narrower, so a
/// wrapped label there loses its last line. A tap sends what is on it, so
/// it has to show all of it.
class ReplyChip extends StatelessWidget {
  const ReplyChip({
    super.key,
    required this.label,
    required this.onPressed,
    this.maxLines = 3,
  });

  final String label;

  /// Null draws it disabled.
  final VoidCallback? onPressed;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final enabled = onPressed != null;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
      side: BorderSide(
        color: enabled
            ? scheme.outlineVariant
            : scheme.onSurface.withValues(alpha: 0.12),
      ),
    );
    return Semantics(
      button: true,
      enabled: enabled,
      child: Material(
        type: MaterialType.transparency,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          customBorder: shape,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 32),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              widthFactor: 1,
              heightFactor: 1,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                child: Text(
                  label,
                  maxLines: maxLines,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: enabled
                        ? scheme.onSurfaceVariant
                        : scheme.onSurface.withValues(alpha: 0.38),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
