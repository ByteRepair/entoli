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

  /// Whether a folder is read quicker than a spinner would be worth.
  bool get readsAtOnce => _workspace.isOnDevice;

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

  /// Opens a closed folder and closes an open one. The first time, one that
  /// [readsAtOnce] opens once read, so it unfolds whole rather than over a
  /// spinner; a second tap before the read lands opens it all the same.
  Future<void> toggle(WorkspaceNode folder) async {
    if (readsAtOnce && !folder.expanded && folder.children == null) {
      // Opened as the read lands, so the one rebuild shows both.
      await read(folder, then: () => folder.expanded = true);
      return;
    }
    folder.expanded = !folder.expanded;
    _changed();
    if (folder.expanded && folder.children == null) await read(folder);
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
    await Future.wait([
      for (final dir in {for (final path in paths) p.dirname(path)})
        if (_folderAt(dir) case final folder?) read(folder),
    ]);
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

  /// [from] is at [to] now, renamed: everything the tree holds by path goes
  /// with it — the node, open and with what it held, the open file, what is
  /// picked — so the re-read of its folder finds it where it went.
  void moved(String from, String to) {
    String follow(String path) => path == from
        ? to
        : p.isWithin(from, path)
        ? p.join(to, p.relative(path, from: from))
        : path;

    void carry(WorkspaceNode node) {
      final e = node.entry;
      final path = follow(e.path);
      node.entry = WorkspaceEntry(
        path: path,
        name: p.basename(path),
        isDirectory: e.isDirectory,
        size: e.size,
      );
      node.children?.forEach(carry);
    }

    final parent = _folderAt(p.dirname(from));
    parent?.children?.where((c) => c.path == from).forEach(carry);
    if (_opened case final opened?) _opened = follow(opened);
    final picked = _selected.map(follow).toList();
    _selected
      ..clear()
      ..addAll(picked);
    _changed();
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
  /// for everything under it, so nothing in it is also listed. A folder is
  /// here only when it was picked itself: every file it showed picked one by
  /// one is still those files, so a Delete never reaches one written since. Paths rather
  /// than nodes, since a re-read makes new entries and a folder closed and
  /// opened again keeps what was picked in it.
  Set<String> get selected => UnmodifiableSetView(_selected);
  final _selected = <String>{};

  /// Every folder above something picked, worked out once per change of
  /// the selection rather than once per row.
  Set<String> get _holding => _holdingCache ??= {
    for (final picked in _selected)
      for (
        var dir = p.dirname(picked);
        p.isWithin(root.path, dir);
        dir = p.dirname(dir)
      )
        dir,
  };
  Set<String>? _holdingCache;

  /// Picked itself, or inside a folder that is.
  bool isSelected(WorkspaceNode node) {
    for (var path = node.path; ; path = p.dirname(path)) {
      if (_selected.contains(path)) return true;
      if (!p.isWithin(root.path, path)) return false;
    }
  }

  /// [node]'s checkbox: true picked, false not, and null for a folder with
  /// some of what is in it picked. A folder whose entries are all picked
  /// shows as picked, though the selection holds them rather than it.
  bool? checkOf(WorkspaceNode node) {
    if (isSelected(node)) return true;
    if (!node.isDirectory || !_holding.contains(node.path)) return false;
    final children = node.children;
    return children != null &&
            children.isNotEmpty &&
            children.every((c) => checkOf(c) == true)
        ? true
        : null;
  }

  void startSelecting([WorkspaceNode? first]) {
    _selecting = true;
    if (first != null) _selected.add(first.path);
    _changed();
  }

  /// Picks [node], with all that is in it, or lets it go, with all that is
  /// in it.
  void toggleSelected(WorkspaceNode node) {
    if (!_selecting) return;
    if (checkOf(node) == true) {
      _deselect(node.path);
    } else {
      _selected
        ..removeWhere((s) => p.isWithin(node.path, s))
        ..add(node.path);
    }
    _changed();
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
    _holdingCache = null;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
