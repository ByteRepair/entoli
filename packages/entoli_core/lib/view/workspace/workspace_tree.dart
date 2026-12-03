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

  String get path => entry.path;
  String get name => entry.name;
  bool get isDirectory => entry.isDirectory;
}

/// A line of the tree on screen: an entry, or what an open folder says while
/// it has nothing to show yet.
sealed class WorkspaceRow {
  const WorkspaceRow();
}

final class EntryRow extends WorkspaceRow {
  const EntryRow(this.node);
  final WorkspaceNode node;
}

/// An open folder being read.
final class PendingRow extends WorkspaceRow {
  const PendingRow(this.folder);
  final WorkspaceNode folder;
}

/// An open folder whose read failed.
final class FailedRow extends WorkspaceRow {
  const FailedRow(this.folder);
  final WorkspaceNode folder;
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

  /// Every line on screen, depth first: an open folder's children follow it.
  List<WorkspaceRow> get rows {
    final rows = <WorkspaceRow>[];
    void walk(WorkspaceNode folder) {
      for (final node in folder.children ?? const <WorkspaceNode>[]) {
        rows.add(EntryRow(node));
        if (!node.isDirectory || !node.expanded) continue;
        if (node.error != null) {
          rows.add(FailedRow(node));
        } else if (node.children == null) {
          rows.add(PendingRow(node));
        } else {
          walk(node);
        }
      }
    }

    walk(root);
    return rows;
  }

  /// Opens a closed folder, reading it the first time, and closes an open one.
  Future<void> toggle(WorkspaceNode folder) async {
    folder.expanded = !folder.expanded;
    _changed();
    if (folder.expanded && folder.children == null) await read(folder);
  }

  /// Reads [folder] again, keeping what its children had: an entry still
  /// there stays open, with what it held.
  Future<void> read(WorkspaceNode folder) async {
    try {
      final entries = await _workspace.list(folder.path);
      final kept = {for (final c in folder.children ?? const []) c.path: c};
      folder
        ..children = [
          for (final entry in entries)
            (kept[entry.path]?..entry = entry) ??
                WorkspaceNode._(entry, folder.depth + 1),
        ]
        ..error = null;
    } catch (e) {
      folder.error = e;
    }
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
  Set<String> get selected => Set.unmodifiable(_selected);
  final _selected = <String>{};

  /// The folder the selection is in, once something is picked.
  String? _selectionFolder;

  void startSelecting([WorkspaceNode? first]) {
    _selecting = true;
    if (first != null) _pick(first);
    _changed();
  }

  /// Whether [node] can join the selection: a sibling of what is picked.
  bool canSelect(WorkspaceNode node) =>
      _selecting &&
      (_selectionFolder == null || p.dirname(node.path) == _selectionFolder);

  void toggleSelected(WorkspaceNode node) {
    if (!canSelect(node)) return;
    if (!_selected.remove(node.path)) _pick(node);
    if (_selected.isEmpty) _selectionFolder = null;
    _changed();
  }

  void _pick(WorkspaceNode node) {
    _selected.add(node.path);
    _selectionFolder = p.dirname(node.path);
  }

  void clearSelection() {
    _selecting = false;
    _selected.clear();
    _selectionFolder = null;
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
