import "package:flutter/material.dart";

import "../../model/formatting.dart";
import "../widgets/busy.dart";
import "../widgets/empty_pane.dart";
import "../widgets/paper_slip.dart";
import "workspace_tree.dart";

/// What the tree can ask the explorer for, and what the explorer lets it
/// offer. The tree draws; the explorer holds the disk, the hand-offs and the
/// open file.
abstract interface class WorkspaceActions {
  /// A file tapped: shown in the main view, or handed to another app.
  void openFile(WorkspaceNode file);

  Future<void> newFolder(String dir);
  Future<void> delete(List<String> paths, {bool folder = true});
  Future<void> share(List<String> paths);
  Future<void> showInFileManager(String dir);

  /// Whether anything may be made or deleted: not in a shared chat's.
  bool get canChange;

  /// Whether there is a share sheet to hand an entry to.
  bool get canShare;

  /// The desktop's file manager by name, or null where there is none.
  String? get fileManager;
}

/// What an empty workspace says, in place of the explorer's own words.
typedef WorkspaceEmpty = ({String title, String detail});

/// The explorer's sidebar: a header saying whose workspace this is, with the
/// way out and what can be done at the root, over the tree. Clear, so it
/// lies on the desk beneath it.
class WorkspaceTreePanel extends StatelessWidget {
  const WorkspaceTreePanel({
    super.key,
    required this.tree,
    required this.title,
    required this.actions,
    required this.busy,
    this.whenEmpty,
  });

  final WorkspaceTree tree;
  final String title;
  final WorkspaceActions actions;
  final ValueNotifier<bool> busy;
  final WorkspaceEmpty? whenEmpty;

  @override
  Widget build(BuildContext context) => Material(
    type: MaterialType.transparency,
    child: SafeArea(
      child: ListenableBuilder(
        listenable: tree,
        builder: (context, _) => Column(
          children: [
            _TreeHeader(tree: tree, title: title, actions: actions),
            BusyBar(busy),
            Expanded(child: _body(context)),
          ],
        ),
      ),
    ),
  );

  Widget _body(BuildContext context) {
    final root = tree.root;
    if (root.error case final error?) {
      return EmptyPane(
        icon: Icons.error_outline,
        title: "That folder could not be read",
        detail: "$error",
        action: TextButton(
          onPressed: () => tree.read(root),
          child: const Text("Try again"),
        ),
      );
    }
    if (root.children == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final rows = tree.rows;
    if (rows.isEmpty) {
      return EmptyPane(
        icon: Icons.folder_open,
        title: whenEmpty?.title ?? "Nothing here yet",
        detail:
            whenEmpty?.detail ??
            "The agent's files land here."
                "${actions.canShare ? " Share files to Entoli to add your own." : ""}",
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      itemCount: rows.length,
      itemBuilder: (context, i) => switch (rows[i]) {
        EntryRow(:final node) => WorkspaceEntryTile(
          node: node,
          tree: tree,
          actions: actions,
        ),
        PendingRow(:final folder) => _FolderNote.pending(folder),
        FailedRow(:final folder) => _FolderNote.failed(folder, tree),
      },
    );
  }
}

/// Whose workspace this is and the way out of it, or, while selecting, how
/// many are picked and what can be done with them.
class _TreeHeader extends StatelessWidget {
  const _TreeHeader({
    required this.tree,
    required this.title,
    required this.actions,
  });

  final WorkspaceTree tree;
  final String title;
  final WorkspaceActions actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selected = tree.selected.toList();
    final read = tree.root.children != null && tree.root.error == null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
      child: Row(
        children: [
          const BackButton(),
          Expanded(
            child: Text(
              tree.selecting && selected.isNotEmpty
                  ? "${selected.length} selected"
                  : title,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          if (tree.selecting) ...[
            if (selected.isNotEmpty && actions.canShare)
              IconButton(
                icon: const Icon(Icons.ios_share),
                tooltip: "Share",
                onPressed: () => actions.share(selected),
              ),
            if (selected.isNotEmpty)
              IconButton(
                icon: const Icon(Icons.delete_outline),
                tooltip: "Delete",
                onPressed: () => actions.delete(selected),
              ),
            IconButton(
              icon: const Icon(Icons.close),
              tooltip: "Cancel selection",
              onPressed: tree.clearSelection,
            ),
          ] else ...[
            if (actions.fileManager case final fileManager?)
              IconButton(
                icon: const Icon(Icons.open_in_new),
                tooltip: "Show in $fileManager",
                onPressed: () => actions.showInFileManager(tree.root.path),
              ),
            // What they act on is the listing, not there until it is read.
            if (read && actions.canChange) ...[
              IconButton(
                icon: const Icon(Icons.create_new_folder_outlined),
                tooltip: "New folder",
                onPressed: () => actions.newFolder(tree.root.path),
              ),
              IconButton(
                icon: const Icon(Icons.checklist),
                tooltip: "Select",
                onPressed: tree.startSelecting,
              ),
            ],
          ],
        ],
      ),
    );
  }
}

/// One entry of the tree, indented by its depth. A folder's tap opens or
/// closes it and leaves the main view alone; a file's opens it there, and
/// the open file is a slip of paper laid on the desk.
class WorkspaceEntryTile extends StatelessWidget {
  const WorkspaceEntryTile({
    super.key,
    required this.node,
    required this.tree,
    required this.actions,
  });

  final WorkspaceNode node;
  final WorkspaceTree tree;
  final WorkspaceActions actions;

  /// How far a level steps in.
  static const indent = 16.0;

  void _tap() {
    if (tree.selecting) return tree.toggleSelected(node);
    if (node.isDirectory) {
      tree.toggle(node);
    } else {
      actions.openFile(node);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final faint = theme.colorScheme.onSurfaceVariant;
    final open = node.path == tree.opened;
    return PaperSlip(
      raised: open,
      child: ListTile(
        dense: true,
        selected: open,
        contentPadding: EdgeInsetsDirectional.only(
          start: 4 + node.depth * indent,
          end: 0,
        ),
        horizontalTitleGap: 6,
        minLeadingWidth: 0,
        leading: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (tree.canSelect(node))
              Checkbox(
                value: tree.selected.contains(node.path),
                onChanged: (_) => tree.toggleSelected(node),
              )
            else ...[
              SizedBox.square(
                dimension: 20,
                child: node.isDirectory
                    ? AnimatedRotation(
                        turns: node.expanded ? 0.25 : 0,
                        duration: const Duration(milliseconds: 150),
                        child: Icon(
                          Icons.chevron_right,
                          size: 20,
                          color: faint,
                        ),
                      )
                    : null,
              ),
              const SizedBox(width: 4),
              Icon(
                node.isDirectory
                    ? (node.expanded ? Icons.folder_open : Icons.folder)
                    : Icons.insert_drive_file_outlined,
                size: 20,
              ),
            ],
          ],
        ),
        title: Text(node.name, overflow: TextOverflow.ellipsis),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!node.isDirectory)
              Text(
                formatSize(node.entry.size),
                style: theme.textTheme.bodySmall?.copyWith(color: faint),
              ),
            if (!tree.selecting) _EntryMenu(node: node, actions: actions),
          ],
        ),
        onTap: _tap,
        onLongPress: actions.canChange && !tree.selecting
            ? () => tree.startSelecting(node)
            : null,
      ),
    );
  }
}

/// An entry's own menu: a folder can take a new one, and anything can be
/// shared or deleted where that leads anywhere. Absent with nothing in it.
class _EntryMenu extends StatelessWidget {
  const _EntryMenu({required this.node, required this.actions});

  final WorkspaceNode node;
  final WorkspaceActions actions;

  @override
  Widget build(BuildContext context) {
    final items = <(String, VoidCallback)>[
      if (node.isDirectory && actions.canChange)
        ("New folder…", () => actions.newFolder(node.path)),
      if (actions.canShare) ("Share…", () => actions.share([node.path])),
      if (actions.canChange)
        ("Delete", () => actions.delete([node.path], folder: node.isDirectory)),
    ];
    if (items.isEmpty) return const SizedBox(width: 8);
    return PopupMenuButton<VoidCallback>(
      tooltip: "More",
      iconSize: 18,
      onSelected: (run) => run(),
      itemBuilder: (_) => [
        for (final (label, run) in items)
          PopupMenuItem(value: run, child: Text(label)),
      ],
    );
  }
}

/// What an open folder says in place of its children: still being read, or
/// why it could not be, with Try again.
class _FolderNote extends StatelessWidget {
  const _FolderNote.pending(this.folder) : tree = null;
  const _FolderNote.failed(this.folder, WorkspaceTree this.tree);

  final WorkspaceNode folder;

  /// Set for a failed read, which it is retried through.
  final WorkspaceTree? tree;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tree = this.tree;
    return Padding(
      padding: EdgeInsetsDirectional.only(
        start: 4 + (folder.depth + 1) * WorkspaceEntryTile.indent + 24,
        top: 4,
        bottom: 4,
      ),
      child: tree == null
          ? const Align(
              alignment: AlignmentDirectional.centerStart,
              child: SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          : Row(
              children: [
                Expanded(
                  child: Text(
                    "Could not be read",
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => tree.read(folder),
                  child: const Text("Try again"),
                ),
              ],
            ),
    );
  }
}
