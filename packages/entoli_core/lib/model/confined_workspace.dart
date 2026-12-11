import "dart:convert";

import "package:file/file.dart";
import "package:path/path.dart" as p;

import "workspace.dart";

/// A folder on this device as another device sees it: a [Workspace] rooted at
/// `/`, its paths with forward slashes, which nothing outside the folder can
/// be reached through, a link included.
class ConfinedWorkspace implements Workspace {
  ConfinedWorkspace(this._fs, this._folder, {required this.maxFileBytes})
    : _inner = LocalWorkspace(_fs);

  final FileSystem _fs;
  final String _folder;

  /// The largest file read whole or written.
  final int maxFileBytes;

  final LocalWorkspace _inner;

  @override
  bool get isOnDevice => false;

  @override
  Future<List<WorkspaceEntry>> list(String dir) async => [
    for (final entry in await _inner.list(_locate(dir)))
      if (!_fs.isLinkSync(entry.path)) entry.copyWith(path: _name(entry.path)),
  ];

  @override
  Future<WorkspaceText?> readTextHead(String path) =>
      _inner.readTextHead(_locate(path));

  @override
  Future<String> readText(String path) {
    final file = _locate(path);
    _checkSize(_fs.statSync(file).size, path);
    return _inner.readText(file);
  }

  @override
  Future<void> writeText(String path, String text) {
    _checkSize(utf8.encode(text).length, path);
    return _inner.writeText(_locate(path), text);
  }

  @override
  Future<String> rename(String path, String name) async =>
      _name(await _inner.rename(_locateEntry(path), name));

  @override
  Future<void> createFolder(String dir, String name) {
    _locate(p.posix.join(dir, safeRelativePath(name)));
    return _inner.createFolder(_locate(dir), name);
  }

  @override
  Future<String> createFile(String dir, String name) async {
    _locate(p.posix.join(dir, safeRelativePath(name)));
    return _name(await _inner.createFile(_locate(dir), name));
  }

  @override
  Future<void> deleteEntries(List<String> paths) =>
      _inner.deleteEntries(paths.map(_locateEntry).toList());

  /// Where [path] is on the disk.
  String _locate(String path) {
    var at = _folder;
    for (final segment in path.split("/").where((s) => s.isNotEmpty)) {
      at = p.join(at, segment);
      if (!p.isWithin(_folder, at) || _fs.isLinkSync(at)) {
        throw FileSystemException("Not in this workspace", path);
      }
    }
    return at;
  }

  /// [_locate] for a path that must be below the root.
  String _locateEntry(String path) {
    final at = _locate(path);
    if (at == _folder) {
      throw FileSystemException("The workspace itself stays", path);
    }
    return at;
  }

  String _name(String at) =>
      p.url.joinAll(["/", ...p.split(p.relative(at, from: _folder))]);

  void _checkSize(int bytes, String path) {
    if (bytes > maxFileBytes) {
      throw FileSystemException(
        "Files over ${maxFileBytes ~/ (1024 * 1024)} MB stay on their device",
        path,
      );
    }
  }
}
