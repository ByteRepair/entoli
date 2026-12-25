import "package:flutter/material.dart";
import "package:entoli_core/view/edition.dart" show Corners;

/// A card that is ticked on and off: a wash with a border, a checkbox at its
/// end, and the whole card a tap. One control for the welcome tour's import
/// cards and the import page's list of tools, so the two cannot drift apart.
class CheckboxCard extends StatelessWidget {
  const CheckboxCard({
    super.key,
    required this.checked,
    required this.onChanged,
    required this.title,
    this.subtitle,
    this.leading,
    this.enabled = true,
  });

  final bool checked;
  final ValueChanged<bool> onChanged;
  final String title;
  final String? subtitle;

  /// The mark beside the title, a `ProviderLogoMark` where there is one.
  final Widget? leading;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final subtitle = this.subtitle;
    return Material(
      color: checked ? scheme.surfaceContainerHigh : scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Corners.card),
        side: BorderSide(
          color: checked ? scheme.primary : scheme.outlineVariant,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: CheckboxListTile(
        value: checked,
        onChanged: enabled ? (value) => onChanged(value ?? false) : null,
        secondary: leading,
        title: Text(title, style: Theme.of(context).textTheme.titleSmall),
        subtitle: subtitle == null ? null : Text(subtitle),
        controlAffinity: ListTileControlAffinity.trailing,
        dense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12),
      ),
    );
  }
}
