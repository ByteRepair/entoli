import "package:flutter/material.dart";

/// A row that opens something — a page, a sheet, a system prompt — with the
/// chevron saying so, and [label] beside it for a value read at a glance.
class OpenerRow extends StatelessWidget {
  const OpenerRow({
    super.key,
    required this.title,
    required this.onTap,
    this.icon,
    this.subtitle,
    this.label,
  });

  final String title;

  /// Null draws the row disabled.
  final VoidCallback? onTap;
  final IconData? icon;
  final String? subtitle;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final icon = this.icon;
    final subtitle = this.subtitle;
    final label = this.label;
    return ListTile(
      leading: icon == null ? null : Icon(icon),
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (label != null) Text(label),
          const Icon(Icons.chevron_right),
        ],
      ),
      enabled: onTap != null,
      onTap: onTap,
    );
  }
}
