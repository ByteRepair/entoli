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
/// way out and the selection toggle and nothing else, over the tree, and a
/// footer for what acts on the root or, while selecting, on the selection.
/// Clear, so it lies on the desk beneath it.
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

  /// Whether the root is listed, which what acts on the listing waits for.
  bool get _read => tree.root.children != null && tree.root.error == null;

  @override
  Widget build(BuildContext context) => Material(
    type: MaterialType.transparency,
    child: SafeArea(
      child: ListenableBuilder(
        listenable: tree,
        builder: (context, _) => Column(
          children: [
            _TreeHeader(
              title: title,
              tree: tree,
              canSelect: _read && actions.canChange,
            ),
            BusyBar(busy),
            Expanded(child: _body(context)),
            if (tree.selecting)
              _SelectionFooter(tree: tree, actions: actions)
            else if (_read)
              _RootFooter(root: tree.root.path, actions: actions),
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
    // A local read is quicker than a spinner would be worth.
    final children = root.children;
    if (children == null) return const SizedBox.shrink();
    if (children.isEmpty) {
      return EmptyPane(
        icon: Icons.folder_open,
        title: whenEmpty?.title ?? "Nothing here yet",
        detail:
            whenEmpty?.detail ??
            "The agent's files land here."
                "${actions.canShare ? " Share files to Entoli to add your own." : ""}",
      );
    }
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      children: [
        for (final node in children)
          WorkspaceBranch(
            key: ValueKey(node.path),
            node: node,
            tree: tree,
            actions: actions,
          ),
      ],
    );
  }
}

/// Whose workspace this is, the way out of it, and the one action the
/// header has: starting and ending a selection.
class _TreeHeader extends StatelessWidget {
  const _TreeHeader({
    required this.title,
    required this.tree,
    required this.canSelect,
  });

  final String title;
  final WorkspaceTree tree;
  final bool canSelect;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
    child: Row(
      children: [
        const BackButton(),
        Expanded(
          child: Text(
            title,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
          ),
        ),
        if (tree.selecting)
          IconButton(
            icon: const Icon(Icons.close),
            tooltip: "Cancel selection",
            onPressed: tree.clearSelection,
          )
        else if (canSelect)
          IconButton(
            icon: const Icon(Icons.checklist),
            tooltip: "Select",
            onPressed: tree.startSelecting,
          ),
      ],
    ),
  );
}

/// The foot of the sidebar: a row of small text buttons under a hairline.
class _Footer extends StatelessWidget {
  const _Footer({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      border: Border(
        top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
      ),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(children: children),
    ),
  );
}

/// What acts on the root, which has no row of its own to carry it. Absent
/// where neither leads anywhere.
class _RootFooter extends StatelessWidget {
  const _RootFooter({required this.root, required this.actions});

  final String root;
  final WorkspaceActions actions;

  @override
  Widget build(BuildContext context) {
    final fileManager = actions.fileManager;
    if (!actions.canChange && fileManager == null) {
      return const SizedBox.shrink();
    }
    return _Footer(
      children: [
        if (actions.canChange)
          TextButton.icon(
            icon: const Icon(Icons.create_new_folder_outlined, size: 18),
            label: const Text("New folder"),
            onPressed: () => actions.newFolder(root),
          ),
        const Spacer(),
        if (fileManager != null)
          IconButton(
            icon: const Icon(Icons.open_in_new, size: 18),
            tooltip: "Show in $fileManager",
            onPressed: () => actions.showInFileManager(root),
          ),
      ],
    );
  }
}

/// How many are picked, and what can be done with them.
class _SelectionFooter extends StatelessWidget {
  const _SelectionFooter({required this.tree, required this.actions});

  final WorkspaceTree tree;
  final WorkspaceActions actions;

  @override
  Widget build(BuildContext context) {
    final selected = tree.selected.toList();
    return _Footer(
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 8),
          child: Text(
            selected.isEmpty ? "Pick entries" : "${selected.length} selected",
            style: Theme.of(context).textTheme.labelLarge,
          ),
        ),
        const Spacer(),
        if (actions.canShare)
          IconButton(
            icon: const Icon(Icons.ios_share),
            tooltip: "Share",
            onPressed: selected.isEmpty ? null : () => actions.share(selected),
          ),
        IconButton(
          icon: const Icon(Icons.delete_outline),
          tooltip: "Delete",
          onPressed: selected.isEmpty ? null : () => actions.delete(selected),
        ),
      ],
    );
  }
}

/// An entry and, for a folder, what it holds, which unfolds beneath it as
/// it opens and folds away as it closes. Its own animation, so a folder
/// opening deep in the tree moves only what is below it.
class WorkspaceBranch extends StatefulWidget {
  const WorkspaceBranch({
    super.key,
    required this.node,
    required this.tree,
    required this.actions,
  });

  final WorkspaceNode node;
  final WorkspaceTree tree;
  final WorkspaceActions actions;

  static const duration = Duration(milliseconds: 200);

  @override
  State<WorkspaceBranch> createState() => _WorkspaceBranchState();
}

class _WorkspaceBranchState extends State<WorkspaceBranch>
    with SingleTickerProviderStateMixin {
  late final _unfold = AnimationController(
    vsync: this,
    duration: WorkspaceBranch.duration,
    value: widget.node.expanded ? 1 : 0,
  )..addStatusListener((_) => setState(() {}));

  late final _height = CurvedAnimation(
    parent: _unfold,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );

  // The node is the tree's and changes in place: the tree's notifier
  // rebuilds the panel, and each rebuild lands here.
  @override
  void didUpdateWidget(WorkspaceBranch old) {
    super.didUpdateWidget(old);
    if (widget.node.expanded) {
      _unfold.forward();
    } else {
      _unfold.reverse();
    }
  }

  @override
  void dispose() {
    _height.dispose();
    _unfold.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final node = widget.node;
    final tile = WorkspaceEntryTile(
      node: node,
      tree: widget.tree,
      actions: widget.actions,
    );
    if (!node.isDirectory) return tile;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        tile,
        // Folded away, what it holds is not built at all.
        if (!_unfold.isDismissed)
          SizeTransition(
            sizeFactor: _height,
            axisAlignment: -1,
            child: _contents(node),
          ),
      ],
    );
  }

  Widget _contents(WorkspaceNode folder) {
    if (folder.error != null) {
      return _FolderFailed(folder: folder, tree: widget.tree);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final node in folder.children ?? const <WorkspaceNode>[])
          WorkspaceBranch(
            key: ValueKey(node.path),
            node: node,
            tree: widget.tree,
            actions: widget.actions,
          ),
      ],
    );
  }
}

/// One entry of the tree, indented by its depth. A folder's tap opens or
/// closes it and leaves the main view alone; a file's opens it there, and
/// the open file is a slip of paper laid on the desk. Its icons stay while
/// selecting, so the tree still reads; the checkbox takes the menu's place.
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
            SizedBox.square(
              dimension: 20,
              child: node.isDirectory
                  ? AnimatedRotation(
                      turns: node.expanded ? 0.25 : 0,
                      duration: WorkspaceBranch.duration,
                      child: Icon(Icons.chevron_right, size: 20, color: faint),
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
            ..._end(),
          ],
        ),
        onTap: _tap,
        onLongPress: actions.canChange && !tree.selecting
            ? () => tree.startSelecting(node)
            : null,
      ),
    );
  }

  /// The row's end: the checkbox while selecting, where this entry can join
  /// the selection; otherwise a folder's way to the file manager and the
  /// entry's menu.
  List<Widget> _end() {
    if (tree.selecting) {
      return [
        if (tree.canSelect(node))
          Checkbox(
            value: tree.selected.contains(node.path),
            onChanged: (_) => tree.toggleSelected(node),
          )
        else
          const SizedBox(width: 48),
      ];
    }
    return [
      if (node.isDirectory)
        if (actions.fileManager case final fileManager?)
          IconButton(
            icon: const Icon(Icons.open_in_new),
            iconSize: 18,
            visualDensity: VisualDensity.compact,
            tooltip: "Show in $fileManager",
            onPressed: () => actions.showInFileManager(node.path),
          ),
      _EntryMenu(node: node, actions: actions),
    ];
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

/// What an open folder whose read failed says in place of its children,
/// with Try again.
class _FolderFailed extends StatelessWidget {
  const _FolderFailed({required this.folder, required this.tree});

  final WorkspaceNode folder;
  final WorkspaceTree tree;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsetsDirectional.only(
        start: 4 + (folder.depth + 1) * WorkspaceEntryTile.indent + 24,
      ),
      child: Row(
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
