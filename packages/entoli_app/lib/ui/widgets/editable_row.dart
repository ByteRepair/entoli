import "package:flutter/material.dart";

/// One entry in an editable list: tap the row to change it, the cross to drop
/// it. The provider list, the environment variable lists, a trigger's paths
/// and an integration's folders are the same affordance over different data,
/// which is what makes this shared.
class EditableRow extends StatelessWidget {
  const EditableRow({
    super.key,
    required this.title,
    this.subtitle,
    required this.removeLabel,
    this.onTap,
    required this.onRemove,
    this.detail,
    this.leading,
    this.lost = false,
    this.contentPadding,
  });

  final String title;

  /// Null draws none.
  final String? subtitle;
  final String removeLabel;

  /// Null where an entry is only added and removed, never changed.
  final VoidCallback? onTap;

  /// Null where the list cannot be changed: no cross.
  final VoidCallback? onRemove;

  /// Drawn under the subtitle, for what one kind of entry has to say beyond
  /// a line — a provider's allowances.
  final Widget? detail;

  /// An icon saying what kind of entry it is.
  final IconData? leading;

  /// An entry that no longer reaches what it names, in the error colour.
  final bool lost;

  /// For a list inside a dialog, flush with the fields around it.
  final EdgeInsetsGeometry? contentPadding;

  @override
  Widget build(BuildContext context) {
    final colour = lost ? Theme.of(context).colorScheme.error : null;
    final leading = this.leading;
    final onRemove = this.onRemove;
    return ListTile(
      dense: true,
      contentPadding: contentPadding,
      leading: leading == null ? null : Icon(leading, size: 18, color: colour),
      title: Text(title, style: TextStyle(color: colour)),
      subtitle: detail == null
          ? (subtitle == null ? null : Text(subtitle!))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [if (subtitle != null) Text(subtitle!), detail!],
            ),
      onTap: onTap,
      trailing: onRemove == null
          ? null
          : IconButton(
              icon: const Icon(Icons.close),
              tooltip: removeLabel,
              onPressed: onRemove,
            ),
    );
  }
}
