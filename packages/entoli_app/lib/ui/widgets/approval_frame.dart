import "package:entoli_core/view/fonts.dart";
import "package:flutter/material.dart";

/// The look of a request waiting on the user: an icon and title, an optional
/// note, the thing asked about verbatim in the mono face, and the answers.
/// The chat's `ApprovalBanner` and Cephalon's approval panel are both this.
class ApprovalFrame extends StatelessWidget {
  const ApprovalFrame({
    super.key,
    required this.icon,
    required this.title,
    this.label,
    this.note,
    this.warns = false,
    this.detail,
    this.mostHeight,
    required this.actions,
  });

  final IconData icon;
  final String title;

  /// Small mono text at the end of the title row.
  final String? label;
  final String? note;

  /// Draws the icon and [note] in the error colours.
  final bool warns;
  final String? detail;

  /// Past this [detail] scrolls; null lets it grow.
  final double? mostHeight;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final detail = this.detail;
    final note = this.note;
    final label = this.label;
    Widget? detailText;
    if (detail != null) {
      // Selectable so a command can be copied out and tried, or a path pasted
      // into a rule, before answering.
      detailText = SelectableText(
        detail,
        style: theme.textTheme.bodySmall?.copyWith(
          fontFamily: monoFamily,
          color: scheme.onSurface,
          height: 1.45,
        ),
      );
      if (mostHeight case final most?) {
        detailText = ConstrainedBox(
          constraints: BoxConstraints(maxHeight: most),
          child: SingleChildScrollView(child: detailText),
        );
      }
    }
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        border: Border.all(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: warns
                      ? scheme.errorContainer
                      : scheme.primaryContainer,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  icon,
                  size: 16,
                  color: warns
                      ? scheme.onErrorContainer
                      : scheme.onPrimaryContainer,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (label != null)
                Text(
                  label,
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontFamily: monoFamily,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
          if (note != null) ...[
            const SizedBox(height: 8),
            Text(
              note,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: warns ? scheme.error : scheme.onSurfaceVariant,
              ),
            ),
          ],
          if (detailText != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLowest,
                border: Border.all(color: scheme.outlineVariant),
                borderRadius: BorderRadius.circular(10),
              ),
              child: detailText,
            ),
          ],
          const SizedBox(height: 10),
          // A Wrap, not a Row: four actions on a narrow window overflow a Row
          // past the edge, and the buttons past it are drawn but untappable.
          Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: actions,
          ),
        ],
      ),
    );
  }
}
