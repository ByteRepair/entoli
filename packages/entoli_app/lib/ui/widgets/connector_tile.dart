import "package:flutter/material.dart";

class ConnectorTile extends StatelessWidget {
  const ConnectorTile({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.on,
    required this.onSwitch,
    this.onEdit,
    this.editTooltip,
    this.onTap,
    this.indent = 0,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool on;

  final ValueChanged<bool>? onSwitch;

  final VoidCallback? onEdit;
  final String? editTooltip;
  final VoidCallback? onTap;

  final double indent;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsetsDirectional.only(start: 16 + indent, end: 24),
    leading: Icon(icon),
    title: Text(title),
    subtitle: Text(subtitle),
    onTap: onTap,
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (onEdit != null)
          IconButton(
            icon: const Icon(Icons.edit_outlined),
            tooltip: editTooltip,
            onPressed: onEdit,
          ),
        Switch(value: on, onChanged: onSwitch),
      ],
    ),
  );
}
