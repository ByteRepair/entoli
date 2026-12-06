import "package:entoli_core/agent/integrations/integration.dart";
import "package:entoli_core/model/log.dart" show logFailure;
import "package:flutter/material.dart";

/// The folders a [FolderListField] holds, one row each: drawn in the error
/// colour where it no longer opens, with an X that removes it, and a button
/// that adds one from the system's picker. A folder that no longer opens is
/// removed and picked again; nothing here repairs it.
class FolderListControl extends StatefulWidget {
  const FolderListControl({
    super.key,
    required this.field,
    required this.picker,
    required this.folders,
    required this.onChanged,
  });

  final FolderListField field;
  final PicksFolders picker;
  final List<PickedFolder> folders;
  final ValueChanged<List<PickedFolder>> onChanged;

  @override
  State<FolderListControl> createState() => _FolderListControlState();
}

class _FolderListControlState extends State<FolderListControl> {
  /// Each folder's answer, asked once while the form is open.
  final _opens = <String, Future<bool>>{};

  Future<bool> _opensOf(PickedFolder folder) =>
      _opens[folder.ref] ??= widget.picker.opens(folder);

  Future<void> _add() async {
    final PickedFolder? picked;
    try {
      picked = await widget.picker.pickFolder();
    } catch (e) {
      logFailure("integrations", "the folder picker failed", e);
      return;
    }
    if (picked == null || !mounted) return;
    widget.onChanged([...widget.folders, picked.apartFrom(widget.folders)]);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hint = widget.field.hint;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(widget.field.label, style: theme.textTheme.titleSmall),
        if (hint != null) Text(hint, style: theme.textTheme.bodySmall),
        for (final folder in widget.folders)
          FutureBuilder(
            future: _opensOf(folder),
            builder: (context, opens) {
              final lost = opens.data == false;
              final colour = lost ? theme.colorScheme.error : null;
              return ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.folder_outlined, color: colour),
                title: Text(folder.name, style: TextStyle(color: colour)),
                trailing: IconButton(
                  icon: const Icon(Icons.close),
                  tooltip: "Remove ${folder.name}",
                  onPressed: () => widget.onChanged([
                    for (final kept in widget.folders)
                      if (kept != folder) kept,
                  ]),
                ),
              );
            },
          ),
        TextButton.icon(
          onPressed: _add,
          icon: const Icon(Icons.add),
          label: const Text("Add folder"),
        ),
      ],
    );
  }
}
