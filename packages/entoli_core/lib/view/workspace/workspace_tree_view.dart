import "package:flutter/material.dart";

import "../../model/formatting.dart";
import "../widgets/busy.dart";
import "../widgets/empty_pane.dart";
import "../widgets/page_bar.dart";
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

  /// A file to the app the system gives its kind, even one read here.
  Future<void> openElsewhere(String path);

  Future<void> rename(WorkspaceNode node);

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
/// way out and nothing else; under it a bar for what acts on the root and
/// Select or, while selecting, on the selection; then the tree.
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
            _TreeHeader(title: title),
            if (tree.selecting)
              _SelectionBar(tree: tree, actions: actions)
            else if (_read)
              _RootBar(tree: tree, actions: actions),
            BusyBar(busy),
            Expanded(child: _body(context)),
          ],
        ),
      ),
    ),
  );

  Widget _body(BuildContext context) {
    final root = tree.root;
    final children = root.children;
    // A re-read that fails keeps the listing it had, the failure above it.
    if ((root.error, children) case (final error?, null)) {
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
        if (root.error != null) _FolderFailed(folder: root, tree: tree),
        ..._entries(children, tree, actions),
      ],
    );
  }
}

/// Whose workspace this is, and the way out of it.
class _TreeHeader extends StatelessWidget {
  const _TreeHeader({required this.title});

  final String title;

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
      ],
    ),
  );
}

/// The bar under the header: a row of small buttons over a hairline.
class _ContextBar extends StatelessWidget {
  const _ContextBar({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      border: Border(
        bottom: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
      ),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(children: children),
    ),
  );
}

/// What acts on the root, which has no row of its own to carry it, and the
/// way into a selection. Absent where none of it leads anywhere.
class _RootBar extends StatelessWidget {
  /// The narrowest bar that holds both labels and the file manager's button.
  static const _labelledWidth = 320.0;

  const _RootBar({required this.tree, required this.actions});

  final WorkspaceTree tree;
  final WorkspaceActions actions;

  @override
  Widget build(BuildContext context) {
    final root = tree.root.path;
    final fileManager = actions.fileManager;
    if (!actions.canChange && fileManager == null) {
      return const SizedBox.shrink();
    }
    // A docked sidebar is too narrow for the labels; its buttons are icons.
    return LayoutBuilder(
      builder: (context, box) {
        Widget button(IconData icon, String label, VoidCallback onPressed) =>
            box.maxWidth >= _labelledWidth
            ? TextButton.icon(
                icon: Icon(icon, size: 18),
                label: Text(label),
                onPressed: onPressed,
              )
            : IconButton(
                icon: Icon(icon),
                iconSize: 18,
                tooltip: label,
                onPressed: onPressed,
              );
        return _ContextBar(
          children: [
            if (actions.canChange) ...[
              button(
                Icons.create_new_folder_outlined,
                "New folder",
                () => actions.newFolder(root),
              ),
              button(Icons.checklist, "Select", tree.startSelecting),
            ],
            const Spacer(),
            if (fileManager != null)
              _RevealButton(
                dir: root,
                fileManager: fileManager,
                actions: actions,
              ),
          ],
        );
      },
    );
  }
}

/// How many are picked, what can be done with them, and the way out.
class _SelectionBar extends StatelessWidget {
  const _SelectionBar({required this.tree, required this.actions});

  final WorkspaceTree tree;
  final WorkspaceActions actions;

  @override
  Widget build(BuildContext context) {
    final selected = tree.selected.toList();
    return _ContextBar(
      children: [
        IconButton(
          icon: const Icon(Icons.close),
          iconSize: 18,
          tooltip: "Cancel selection",
          onPressed: tree.clearSelection,
        ),
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 4),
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

/// [nodes] as the tree draws them: a file as its row, a folder as a branch.
List<Widget> _entries(
  List<WorkspaceNode> nodes,
  WorkspaceTree tree,
  WorkspaceActions actions,
) => [
  for (final node in nodes)
    node.isDirectory
        ? WorkspaceBranch(
            key: ValueKey(node.path),
            folder: node,
            tree: tree,
            actions: actions,
          )
        : WorkspaceEntryTile(
            key: ValueKey(node.path),
            node: node,
            tree: tree,
            actions: actions,
          ),
];

/// A folder's row and what it holds, which unfolds beneath it as it opens
/// and folds away as it closes. Its own animation, so a folder opening deep
/// in the tree moves only what is below it.
class WorkspaceBranch extends StatefulWidget {
  const WorkspaceBranch({
    super.key,
    required this.folder,
    required this.tree,
    required this.actions,
  });

  final WorkspaceNode folder;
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
    value: widget.folder.expanded ? 1 : 0,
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
    if (widget.folder.expanded) {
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
    final folder = widget.folder;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WorkspaceEntryTile(
          node: folder,
          tree: widget.tree,
          actions: widget.actions,
        ),
        // Folded away, what it holds is not built at all.
        if (!_unfold.isDismissed)
          SizeTransition(
            sizeFactor: _height,
            axisAlignment: -1,
            child: _contents(folder),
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
      children: _entries(
        folder.children ?? const [],
        widget.tree,
        widget.actions,
      ),
    );
  }
}

/// One entry of the tree, indented by its depth. A folder's tap opens or
/// closes it and leaves the main view alone; a file's opens it there, and
/// the open file is a slip of paper laid on the desk. While selecting a tap
/// picks, and a folder's chevron still opens and closes it; its icons stay,
/// so the tree still reads, and the checkbox takes the menu's place.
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
              dimension: 24,
              // Its own target, so it opens and closes while the row's tap
              // picks.
              child: node.isDirectory
                  ? GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => tree.toggle(node),
                      child: AnimatedRotation(
                        turns: node.expanded ? 0.25 : 0,
                        duration: WorkspaceBranch.duration,
                        child: Icon(
                          Icons.chevron_right,
                          size: 20,
                          color: faint,
                        ),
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

  /// The row's end: the checkbox while selecting, a folder's showing how
  /// much of it is picked; otherwise the entry's menu.
  List<Widget> _end() => [
    if (tree.selecting)
      Checkbox(
        tristate: true,
        value: tree.checkOf(node),
        onChanged: (_) => tree.toggleSelected(node),
      )
    else
      _EntryMenu(node: node, actions: actions),
  ];
}

/// An entry's own menu, each item with its icon: a file opens in another
/// app, a folder takes a new one or shows in the file manager, and anything
/// can be renamed, shared or deleted where that leads anywhere. Absent with
/// nothing in it.
class _EntryMenu extends StatelessWidget {
  const _EntryMenu({required this.node, required this.actions});

  final WorkspaceNode node;
  final WorkspaceActions actions;

  @override
  Widget build(BuildContext context) {
    final fileManager = actions.fileManager;
    final items = [
      if (!node.isDirectory)
        PageMenuItem(
          label: "Open in another app",
          icon: Icons.open_in_new,
          onSelected: () => actions.openElsewhere(node.path),
        ),
      if (node.isDirectory && actions.canChange)
        PageMenuItem(
          label: "New folder…",
          icon: Icons.create_new_folder_outlined,
          onSelected: () => actions.newFolder(node.path),
        ),
      if (node.isDirectory && fileManager != null)
        PageMenuItem(
          label: "Show in $fileManager",
          icon: Icons.folder_open_outlined,
          onSelected: () => actions.showInFileManager(node.path),
        ),
      if (actions.canChange)
        PageMenuItem(
          label: "Rename…",
          icon: Icons.drive_file_rename_outline,
          onSelected: () => actions.rename(node),
        ),
      if (actions.canShare)
        PageMenuItem(
          label: "Share…",
          icon: Icons.ios_share,
          onSelected: () => actions.share([node.path]),
        ),
      if (actions.canChange)
        PageMenuItem(
          label: "Delete",
          icon: Icons.delete_outline,
          onSelected: () =>
              actions.delete([node.path], folder: node.isDirectory),
        ),
    ];
    if (items.isEmpty) return const SizedBox(width: 8);
    return PageMenuButton(label: "More", items: items, iconSize: 18);
  }
}

/// The root to the desktop's file manager, in the bar under the header; a
/// folder's is in its menu.
class _RevealButton extends StatelessWidget {
  const _RevealButton({
    required this.dir,
    required this.fileManager,
    required this.actions,
  });

  final String dir;
  final String fileManager;
  final WorkspaceActions actions;

  @override
  Widget build(BuildContext context) => IconButton(
    icon: const Icon(Icons.folder_open_outlined),
    iconSize: 18,
    visualDensity: VisualDensity.compact,
    tooltip: "Show in $fileManager",
    onPressed: () => actions.showInFileManager(dir),
  );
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
