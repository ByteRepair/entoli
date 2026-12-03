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

  /// What a delete or a share acts on: each entry picked, a folder standing
  /// for everything under it, so nothing in it is also listed. Paths rather
  /// than nodes, since a re-read makes new entries and a folder closed and
  /// opened again keeps what was picked in it.
  Set<String> get selected => UnmodifiableSetView(_selected);
  final _selected = <String>{};

  /// Picked itself, or inside a folder that is.
  bool isSelected(WorkspaceNode node) =>
      _selected.any((s) => s == node.path || p.isWithin(s, node.path));

  /// [node]'s checkbox: true picked, false not, and null for a folder with
  /// some of what is in it picked.
  bool? checkOf(WorkspaceNode node) {
    if (isSelected(node)) return true;
    if (node.isDirectory && _selected.any((s) => p.isWithin(node.path, s))) {
      return null;
    }
    return false;
  }

  void startSelecting([WorkspaceNode? first]) {
    _selecting = true;
    if (first != null) _select(first.path);
    _changed();
  }

  /// Picks [node], with all that is in it, or lets it go, with all that is
  /// in it.
  void toggleSelected(WorkspaceNode node) {
    if (!_selecting) return;
    if (isSelected(node)) {
      _deselect(node.path);
    } else {
      _select(node.path);
    }
    _changed();
  }

  void _select(String path) {
    _selected
      ..removeWhere((s) => p.isWithin(path, s))
      ..add(path);
    // A folder with everything in it picked is the folder picked.
    var folder = _folderAt(p.dirname(path));
    while (folder != null && folder != root) {
      final children = folder.children ?? const <WorkspaceNode>[];
      if (!children.every((c) => _selected.contains(c.path))) break;
      _selected
        ..removeWhere((s) => p.isWithin(folder!.path, s))
        ..add(folder.path);
      folder = _folderAt(p.dirname(folder.path));
    }
  }

  void _deselect(String path) {
    _selected.removeWhere((s) => s == path || p.isWithin(path, s));
    // A folder above held it: what it held besides stays picked.
    final holder = _selected.firstWhereOrNull((s) => p.isWithin(s, path));
    if (holder == null) return;
    _selected.remove(holder);
    var folder = _folderAt(holder);
    while (folder != null) {
      WorkspaceNode? towards;
      for (final child in folder.children ?? const <WorkspaceNode>[]) {
        if (child.path == path) continue;
        if (p.isWithin(child.path, path)) {
          towards = child;
        } else {
          _selected.add(child.path);
        }
      }
      folder = towards;
    }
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
