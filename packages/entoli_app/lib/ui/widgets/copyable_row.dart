import "package:flutter/material.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/dialogs.dart";

/// A value shown to be copied: its name, the value, and the copy button,
/// which says [said] once it has.
class CopyableRow extends StatelessWidget {
  const CopyableRow({
    super.key,
    required this.title,
    required this.value,
    required this.said,
  });

  final String title;
  final String value;
  final String said;

  @override
  Widget build(BuildContext context) => ListTile(
    title: Text(title),
    subtitle: Text(value),
    trailing: IconButton(
      icon: const Icon(Icons.copy),
      tooltip: context.tr.common.copy,
      onPressed: () => copyToClipboard(context, value, said: said),
    ),
  );
}
