import 'dart:io';

import 'package:entoli_core/model/log.dart' show logFailure;
import 'package:entoli_core/model/media_tools.dart'
    show ImageOp, MediaOp, PdfOp;
import 'package:path/path.dart' as p;

enum _StageKind { file, dir }

final _fileWrites = {
  PdfOp.merge.op,
  MediaOp.convert.op,
  MediaOp.thumbnail.op,
  ImageOp.convert.op,
  ImageOp.resize.op,
  ImageOp.crop.op,
  ImageOp.rotate.op,
};

/// A staging move or write that cannot complete; [message] is what the call
/// answers.
class MediaStageError implements Exception {
  MediaStageError(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Stages one media write under a temporary directory and moves it into place
/// only after the shim succeeds, so a failed or cancelled call leaves the
/// destination as it was. The shim itself writes only the staged path it is
/// given; every caller of [NativeTools] gets this behavior, which is why it
/// lives in the MIT media package rather than in the core's tools.
class MediaStaging {
  MediaStaging._(this._tempDir, this._kind, this._destination, this._staged);

  final String _tempDir;
  final _StageKind _kind;
  final String _destination;
  final String _staged;

  static int _sequence = 0;

  /// The staging area for [op], or null when [op] reads only.
  ///
  /// A write's destination comes from `output`, or from `out_dir` for a page
  /// render. [root] is the directory to stage under (the chat's `.entoli-tmp`);
  /// without one, a unique directory under the system temp is used.
  static Future<MediaStaging?> prepare(
    String op,
    Map<String, Object?> args, {
    String? root,
    int callId = 0,
  }) async {
    final key = op == PdfOp.render.op
        ? "out_dir"
        : _fileWrites.contains(op)
        ? "output"
        : null;
    if (key == null) return null;
    final destination = args[key];
    if (destination is! String || destination.isEmpty) {
      throw MediaStageError("A media write needs the $key path.");
    }
    final tempDir = _tempPath(root, callId);
    await Directory(tempDir).create(recursive: true);
    if (key == "out_dir") {
      return MediaStaging._(tempDir, _StageKind.dir, destination, tempDir);
    }
    return MediaStaging._(
      tempDir,
      _StageKind.file,
      destination,
      p.join(tempDir, p.basename(destination)),
    );
  }

  static String _tempPath(String? root, int callId) {
    final unique =
        "media-$callId-${DateTime.now().microsecondsSinceEpoch}-${_sequence++}";
    if (root != null && root.isNotEmpty) return p.join(root, unique);
    return p.join(Directory.systemTemp.path, "entoli-$unique");
  }

  static String _sibling(String to, String tag) => _unique("$to.entoli-$tag");

  static String _unique(String base) =>
      "$base-${DateTime.now().microsecondsSinceEpoch}-${_sequence++}";

  /// The request [args] with the write redirected into the staging area.
  Map<String, Object?> stage(Map<String, Object?> args) {
    final staged = Map<String, Object?>.of(args);
    if (_kind == _StageKind.file) {
      staged.remove("out_dir");
      staged["output"] = _staged;
    } else {
      staged.remove("output");
      staged["out_dir"] = _staged;
    }
    return staged;
  }

  /// Moves what the call wrote into its destination and answers [result] with
  /// the destination paths in place of the staged ones.
  Future<Object?> commit(Object? result) => switch (_kind) {
    _StageKind.file => _commitFile(result),
    _StageKind.dir => _commitDir(result),
  };

  Future<Object?> _commitFile(Object? result) async {
    final exists = File(_staged).existsSync();
    final reported = result is Map ? result["output"] : null;
    if (!exists) {
      if (reported is String && p.equals(reported, _staged)) {
        throw MediaStageError("The media operation wrote no output file.");
      }
      return result;
    }
    await _moveFile(_staged, _destination);
    if (result is! Map) return result;
    final copy = Map<Object?, Object?>.from(result);
    copy["output"] = _destination;
    return copy;
  }

  Future<Object?> _commitDir(Object? result) async {
    final staged = _stagedFiles();
    final listed = result is Map && result["files"] is List
        ? result["files"] as List
        : null;
    if (staged.isEmpty) {
      if (listed != null) {
        for (final item in listed) {
          if (item is String && p.isWithin(_staged, item)) {
            throw MediaStageError("The media operation wrote no output file.");
          }
        }
      }
      return result;
    }
    final byName = <String, String>{};
    for (final file in staged) {
      byName.putIfAbsent(p.basename(file), () => file);
    }
    final moves = <({String from, String to})>[];
    final mapped = <Object?>[];
    final seen = <String>{};
    if (listed != null) {
      for (final item in listed) {
        final from = item is String
            ? (p.isWithin(_staged, item) ? item : byName[p.basename(item)])
            : null;
        if (from == null) {
          mapped.add(item);
          continue;
        }
        final to = item is String && !p.isWithin(_staged, item)
            ? item
            : p.join(_destination, p.basename(from));
        if (!seen.add(to)) continue;
        moves.add((from: from, to: to));
        mapped.add(to);
      }
    }
    for (final from in staged) {
      final to = p.join(_destination, p.basename(from));
      if (!seen.add(to)) continue;
      moves.add((from: from, to: to));
      mapped.add(to);
    }
    await _commitMoves(moves);
    if (result is! Map) return mapped;
    final copy = Map<Object?, Object?>.from(result);
    copy["files"] = mapped;
    return copy;
  }

  List<String> _stagedFiles() {
    final dir = Directory(_tempDir);
    if (!dir.existsSync()) return const [];
    return [
      for (final entity in dir.listSync(recursive: true))
        if (entity is File) entity.path,
    ];
  }

  Future<void> _commitMoves(List<({String from, String to})> moves) async {
    for (final move in moves) {
      if (!File(move.from).existsSync()) {
        throw MediaStageError("The media operation wrote no output file.");
      }
      if (FileSystemEntity.typeSync(move.to, followLinks: false) ==
          FileSystemEntityType.directory) {
        throw MediaStageError("Cannot replace the directory ${move.to}.");
      }
    }
    for (final dir in {for (final move in moves) p.dirname(move.to)}) {
      await Directory(dir).create(recursive: true);
    }
    final prepared = <({String sibling, String to})>[];
    final backups = <({String to, String backup})>[];
    final placed = <String>[];
    try {
      for (final move in moves) {
        final sibling = _sibling(move.to, "new");
        await _prepareSibling(move.from, sibling);
        prepared.add((sibling: sibling, to: move.to));
      }
      for (final move in moves) {
        if (FileSystemEntity.typeSync(move.to, followLinks: false) ==
            FileSystemEntityType.notFound) {
          continue;
        }
        final backup = _sibling(move.to, "old");
        await File(move.to).rename(backup);
        backups.add((to: move.to, backup: backup));
      }
      for (final item in prepared) {
        await File(item.sibling).rename(item.to);
        placed.add(item.to);
      }
    } catch (e) {
      for (final to in placed) {
        await _deleteIfExists(to);
      }
      for (final backup in backups.reversed) {
        if (!File(backup.backup).existsSync()) continue;
        try {
          await File(backup.backup).rename(backup.to);
        } catch (restore) {
          logFailure("media", "could not restore a media output", restore);
        }
      }
      for (final item in prepared) {
        await _deleteIfExists(item.sibling);
      }
      if (e is MediaStageError) rethrow;
      throw MediaStageError("Cannot move the media output: $e");
    }
    for (final backup in backups) {
      await _deleteIfExists(backup.backup);
    }
  }

  Future<void> _prepareSibling(String from, String sibling) async {
    try {
      await File(from).rename(sibling);
      return;
    } on FileSystemException {
      // Cross-filesystem: copy beside the destination so the final rename is
      // local and atomic.
    }
    try {
      await File(from).copy(sibling);
    } catch (e) {
      throw MediaStageError("Cannot stage the media output: $e");
    }
  }

  Future<void> _moveFile(String from, String to) async {
    final source = File(from);
    if (!source.existsSync()) {
      throw MediaStageError("The media operation wrote no output file.");
    }
    await Directory(p.dirname(to)).create(recursive: true);
    final sibling = _sibling(to, "new");
    try {
      await _prepareSibling(from, sibling);
      await File(sibling).rename(to);
    } catch (e) {
      await _deleteIfExists(sibling);
      if (e is MediaStageError) rethrow;
      throw MediaStageError("Cannot move the media output to $to: $e");
    }
  }

  Future<void> _deleteIfExists(String path) async {
    final file = File(path);
    if (!file.existsSync()) return;
    try {
      await file.delete();
    } catch (e) {
      logFailure("media", "could not remove a temporary media file", e);
    }
  }

  /// Removes the staging directory and anything left in it.
  Future<void> cleanup() async {
    final dir = Directory(_tempDir);
    if (!dir.existsSync()) return;
    try {
      await dir.delete(recursive: true);
    } catch (e) {
      logFailure("media", "could not remove the media temp directory", e);
    }
  }
}
