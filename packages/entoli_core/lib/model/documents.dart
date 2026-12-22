import "dart:convert";

import "package:file/file.dart";

import "file_errors.dart";
import "keyed_queue.dart";

/// Suffix of the file a write lands in before its rename; backups skip it.
const writingSuffix = ".writing";

/// A write nothing else can overlap; [RenameWriter] queues the rest.
Future<void> writeThroughRename(
  FileSystem fs,
  String path,
  List<int> bytes,
) async {
  final temp = fs.file("$path$writingSuffix");
  await temp.writeAsBytes(bytes);
  await temp.rename(path);
}

/// The one writer of a path, queued per path so the fixed temp name is safe;
/// the caller that owns the parent directory creates it.
class RenameWriter {
  RenameWriter(FileSystem fs)
    : _writeOne = ((path, bytes) => writeThroughRename(fs, path, bytes));

  /// A writer that runs the given write in place of the rename, so queue
  /// behaviour needs no filesystem at all.
  RenameWriter.over(this._writeOne);

  final Future<void> Function(String path, List<int> bytes) _writeOne;

  final _writes = KeyedQueue();

  int get pendingWrites => _writes.length;

  Future<void> write(String path, String text) =>
      writeBytes(path, utf8.encode(text));

  Future<void> writeBytes(String path, List<int> bytes) =>
      _writes.run(path, () => _writeOne(path, bytes));
}

/// `settings.json` and each project's `project.json`, read once and cached — a
/// file edited behind the app's back waits for a restart.
class Documents {
  Documents(this._fs) : _writes = RenameWriter(_fs);

  final FileSystem _fs;

  final RenameWriter _writes;

  /// Null for a file that was not there when it was first asked for.
  final Map<String, String?> _texts = {};

  /// Null where the file has nothing; the caller uses its defaults.
  String? read(String path) => _texts.putIfAbsent(path, () {
    try {
      return _fs.file(path).readAsStringSync();
    } on FileSystemException catch (e) {
      if (e.isNotFound) return null;
      rethrow;
    }
  });

  /// Written through a rename: `writeAsString` truncates first, so a read
  /// landing in between finds an empty file.
  Future<void> write(String path, String text) {
    _texts[path] = text;
    return _writes.write(path, text);
  }

  /// Drops the cached copy so a file made again at [path] is read fresh.
  void forget(String path) => _texts.remove(path);
}
