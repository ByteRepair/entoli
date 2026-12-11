import "package:flutter/material.dart";

import "../../model/formatting.dart";
import "../../model/l10n/translation.dart";
import "../translation.dart";
import "../widgets/busy.dart";
import "../widgets/empty_pane.dart";
import "../widgets/page_bar.dart";
import "../widgets/paper_slip.dart";
import "../widgets/side_panel_bars.dart";
import "../widgets/unfold.dart";
import "workspace_tree.dart";

/// What the tree can ask the explorer for, and what the explorer lets it
/// offer. The tree draws; the explorer holds the disk, the hand-offs and the
/// open file.
abstract interface class WorkspaceActions {
  /// A file tapped: shown in the main view, or handed to another app.
  void openFile(WorkspaceNode file);

  Future<void> newFolder(String dir);

  /// An empty file in [dir], opened.
  Future<void> newFile(String dir);

  Future<void> delete(List<String> paths, {bool folder = true});
  Future<void> share(List<String> paths);
  Future<void> showInFileManager(String dir);

  /// A file to the app the system gives its kind, even one read here.
  Future<void> openElsewhere(String path);

  Future<void> rename(WorkspaceNode node);

  /// Whether anything may be made or deleted: not in a shared chat's.
  bool get canChange;

  /// Whether a file can be handed to another app.
  bool get canOpenElsewhere;

  /// Whether there is a share sheet to hand an entry to.
  bool get canShare;

  /// The desktop's file manager by name, or null where there is none.
  Phrase? get fileManager;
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
    this.banner,
  });

  final WorkspaceTree tree;
  final String title;
  final WorkspaceActions actions;
  final ValueNotifier<bool> busy;
  final WorkspaceEmpty? whenEmpty;

  /// Under the header.
  final Widget? banner;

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
            SidePanelHeader(title: title),
            ?banner,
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
        title: context.tr.view.thatFolderCouldNotBe,
        detail: "$error",
        action: TextButton(
          onPressed: () => tree.read(root),
          child: Text(context.tr.common.tryAgain),
        ),
      );
    }
    if (children == null) {
      return tree.readsAtOnce
          ? const SizedBox.shrink()
          : const Center(child: CircularProgressIndicator());
    }
    if (children.isEmpty) {
      return EmptyPane(
        icon: Icons.folder_open,
        title: whenEmpty?.title ?? context.tr.view.nothingHereYet,
        detail:
            whenEmpty?.detail ??
            (actions.canShare
                ? context.tr.view.theAgentsFilesLandHereShare
                : context.tr.view.theAgentsFilesLandHere),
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

/// What acts on the root, which has no row of its own to carry it, and the
/// way into a selection. Absent where none of it leads anywhere.
class _RootBar extends StatelessWidget {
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
    return SidePanelBar(
      actions: [
        if (actions.canChange) ...[
          PageMenuItem(
            label: context.tr.view.newFolder,
            icon: Icons.create_new_folder_outlined,
            onSelected: () => actions.newFolder(root),
          ),
          PageMenuItem(
            label: context.tr.view.newFile,
            icon: Icons.note_add_outlined,
            onSelected: () => actions.newFile(root),
          ),
          PageMenuItem(
            label: context.tr.view.select,
            icon: Icons.checklist,
            onSelected: tree.startSelecting,
          ),
        ],
      ],
      children: [
        const Spacer(),
        if (fileManager != null)
          _RevealButton(dir: root, fileManager: fileManager, actions: actions),
      ],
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
    return SidePanelBar(
      children: [
        IconButton(
          icon: const Icon(Icons.close),
          iconSize: 18,
          tooltip: context.tr.view.cancelSelection,
          onPressed: tree.clearSelection,
        ),
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 4),
          child: Text(
            selected.isEmpty
                ? context.tr.view.pickEntries
                : context.tr.view.nSelected(n: selected.length),
            style: Theme.of(context).textTheme.labelLarge,
          ),
        ),
        const Spacer(),
        if (actions.canShare)
          IconButton(
            icon: const Icon(Icons.ios_share),
            tooltip: context.tr.common.share,
            onPressed: selected.isEmpty ? null : () => actions.share(selected),
          ),
        IconButton(
          icon: const Icon(Icons.delete_outline),
          tooltip: context.tr.common.delete,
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
class WorkspaceBranch extends StatelessWidget {
  const WorkspaceBranch({
    super.key,
    required this.folder,
    required this.tree,
    required this.actions,
  });

  final WorkspaceNode folder;
  final WorkspaceTree tree;
  final WorkspaceActions actions;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      WorkspaceEntryTile(node: folder, tree: tree, actions: actions),
      Unfold(open: folder.expanded, builder: (_) => _contents()),
    ],
  );

  Widget _contents() {
    if (folder.error != null) {
      return _FolderFailed(folder: folder, tree: tree);
    }
    final children = folder.children;
    if (children == null) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(8),
          child: SizedBox.square(
            dimension: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: _entries(children, tree, actions),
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
                      child: UnfoldTurn(
                        open: node.expanded,
                        turns: 0.25,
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
      if (!node.isDirectory && actions.canOpenElsewhere)
        PageMenuItem(
          label: context.tr.view.openInAnotherApp,
          icon: Icons.open_in_new,
          onSelected: () => actions.openElsewhere(node.path),
        ),
      if (node.isDirectory && actions.canChange) ...[
        PageMenuItem(
          label: context.tr.view.newFolderItem,
          icon: Icons.create_new_folder_outlined,
          onSelected: () => actions.newFolder(node.path),
        ),
        PageMenuItem(
          label: context.tr.view.newFileItem,
          icon: Icons.note_add_outlined,
          onSelected: () => actions.newFile(node.path),
        ),
      ],
      if (fileManager case final fileManager? when node.isDirectory)
        PageMenuItem(
          label: context.tr.view.showInFileManager(
            fileManager: fileManager.said(context.tr),
          ),
          icon: Icons.folder_open_outlined,
          onSelected: () => actions.showInFileManager(node.path),
        ),
      if (actions.canChange)
        PageMenuItem(
          label: context.tr.view.rename,
          icon: Icons.drive_file_rename_outline,
          onSelected: () => actions.rename(node),
        ),
      if (actions.canShare)
        PageMenuItem(
          label: context.tr.view.share,
          icon: Icons.ios_share,
          onSelected: () => actions.share([node.path]),
        ),
      if (actions.canChange)
        PageMenuItem(
          label: context.tr.common.delete,
          icon: Icons.delete_outline,
          onSelected: () =>
              actions.delete([node.path], folder: node.isDirectory),
        ),
    ];
    if (items.isEmpty) return const SizedBox(width: 8);
    return PageMenuButton(
      label: context.tr.view.more,
      items: items,
      iconSize: 18,
    );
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
  final Phrase fileManager;
  final WorkspaceActions actions;

  @override
  Widget build(BuildContext context) => IconButton(
    icon: const Icon(Icons.folder_open_outlined),
    iconSize: 18,
    visualDensity: VisualDensity.compact,
    tooltip: context.tr.view.showInFileManager(
      fileManager: fileManager.said(context.tr),
    ),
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
              context.tr.view.couldNotBeRead,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ),
          TextButton(
            onPressed: () => tree.read(folder),
            child: Text(context.tr.common.tryAgain),
          ),
        ],
      ),
    );
  }
}
