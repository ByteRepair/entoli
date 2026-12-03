import "package:collection/collection.dart";
import "package:flutter/foundation.dart";
import "package:path/path.dart" as p;

import "../../model/workspace.dart";

/// One entry of the tree. A folder holds its children once it has been read,
/// and keeps them, and whether it is open, across a re-read of its parent.
class WorkspaceNode {
  WorkspaceNode._(this.entry, this.depth);

  WorkspaceEntry entry;

  /// How far under the root: its top entries are 0.
  final int depth;

  bool expanded = false;

  /// Null until read.
  List<WorkspaceNode>? children;

  /// Why the last read failed, until one succeeds.
  Object? error;

  /// Reads begun, so one that lands after a later one is dropped.
  int _reads = 0;

  String get path => entry.path;
  String get name => entry.name;
  bool get isDirectory => entry.isDirectory;
}

/// The workspace explorer's state: the tree read so far, which folders are
/// open, which file is open in the main view, and what is selected. Folders
/// are read when first opened, never ahead.
///
/// A selection is one folder's — the share sheet is handed a flat staging
/// directory, where two `README`s from two folders would collide — so only
/// the first pick's siblings can join it.
class WorkspaceTree extends ChangeNotifier {
  WorkspaceTree(this._workspace, String root)
    : root = WorkspaceNode._(
        WorkspaceEntry(
          path: root,
          name: p.basename(root),
          isDirectory: true,
          size: 0,
        ),
        -1,
      )..expanded = true;

  final Workspace _workspace;
  final WorkspaceNode root;
  var _disposed = false;

  /// The file the main view shows.
  String? get opened => _opened;
  String? _opened;
  set opened(String? path) {
    if (path == _opened) return;
    _opened = path;
    _changed();
  }

  /// Opens a closed folder and closes an open one. The first time, it opens
  /// once read, so it unfolds whole rather than over a spinner; a second tap
  /// before the read lands opens it all the same.
  Future<void> toggle(WorkspaceNode folder) async {
    if (!folder.expanded && folder.children == null) {
      // Opened as the read lands, so the one rebuild shows both.
      await read(folder, then: () => folder.expanded = true);
      return;
    }
    folder.expanded = !folder.expanded;
    _changed();
  }

  /// Reads [folder] again, keeping what its children had: an entry still
  /// there stays open, with what it held. [then] runs with what was read, in
  /// the same rebuild. A read overtaken by a later one of the same folder
  /// lands nothing, since it lists what was there before.
  Future<void> read(WorkspaceNode folder, {VoidCallback? then}) async {
    final ticket = ++folder._reads;
    try {
      final entries = await _workspace.list(folder.path);
      if (ticket != folder._reads) return;
      final kept = {for (final c in folder.children ?? const []) c.path: c};
      folder
        ..children = [
          for (final entry in entries)
            (kept[entry.path]?..entry = entry) ??
                WorkspaceNode._(entry, folder.depth + 1),
        ]
        ..error = null;
    } catch (e) {
      if (ticket != folder._reads) return;
      folder.error = e;
    }
    then?.call();
    _changed();
  }

  /// Reads again whichever folders held [paths]: after a delete, or after
  /// something was made in one of them.
  Future<void> reread(Iterable<String> paths) async {
    for (final dir in {for (final path in paths) p.dirname(path)}) {
      if (_folderAt(dir) case final folder?) await read(folder);
    }
  }

  /// The folder at [path] as the tree has it, root included, if it has been
  /// read down to.
  WorkspaceNode? _folderAt(String path) {
    if (path == root.path) return root;
    WorkspaceNode? find(WorkspaceNode folder) {
      for (final node in folder.children ?? const <WorkspaceNode>[]) {
        if (node.path == path) return node;
        if (node.isDirectory && p.isWithin(node.path, path)) return find(node);
      }
      return null;
    }

    return find(root);
  }

  /// Opens [dir] after something was made in it, and reads it again.
  Future<void> reveal(String dir) async {
    final folder = _folderAt(dir);
    if (folder == null) return;
    folder.expanded = true;
    await read(folder);
  }

  bool get selecting => _selecting;
  var _selecting = false;

  /// Paths rather than nodes: a re-read makes new entries.
  Set<String> get selected => UnmodifiableSetView(_selected);
  final _selected = <String>{};

  bool isSelected(WorkspaceNode node) => _selected.contains(node.path);

  /// The folder the selection is in, once something is picked.
  String? get _selectionFolder =>
      _selected.isEmpty ? null : p.dirname(_selected.first);

  void startSelecting([WorkspaceNode? first]) {
    _selecting = true;
    if (first != null) _selected.add(first.path);
    _changed();
  }

  /// Whether [node] can join the selection: a sibling of what is picked.
  bool canSelect(WorkspaceNode node) =>
      _selecting &&
      (_selectionFolder == null || p.dirname(node.path) == _selectionFolder);

  void toggleSelected(WorkspaceNode node) {
    if (!canSelect(node)) return;
    if (!_selected.remove(node.path)) _selected.add(node.path);
    _changed();
  }

  void clearSelection() {
    _selecting = false;
    _selected.clear();
    _changed();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
