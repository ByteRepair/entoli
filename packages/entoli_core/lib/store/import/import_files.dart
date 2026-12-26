import "dart:convert";

import "package:archive/archive.dart" show ZstdDecoder;
import "package:file/file.dart";
import "package:path/path.dart" as p;

/// Reading the files an import source finds: the tolerant readers every source
/// shares, composed in rather than copied. A file that will not read, or a
/// line that is not JSON, is one line in the `issues` the call is given —
/// the list of the kind it belongs to — and never a throw.
class ImportFiles {
  ImportFiles(this.fs);

  final FileSystem fs;

  /// The directories directly under [dir], sorted.
  List<Directory> dirsIn(String dir, {required List<String> issues}) =>
      _list<Directory>(
        dir,
        issues,
        (entity) => entity is Directory ? entity : null,
      );

  /// The files directly under [dir] whose name ends with [suffix], sorted.
  List<File> filesIn(
    String dir, {
    String suffix = "",
    required List<String> issues,
  }) => _list<File>(dir, issues, (entity) {
    if (entity is! File) return null;
    if (suffix.isNotEmpty && !entity.path.endsWith(suffix)) return null;
    return entity;
  });

  /// Every file under [dir] whose name ends with any of [suffixes], sorted.
  List<File> filesUnder(
    String dir, {
    Set<String> suffixes = const {},
    required List<String> issues,
  }) => _list<File>(dir, issues, (entity) {
    if (entity is! File) return null;
    final path = entity.path;
    if (suffixes.isNotEmpty && !suffixes.any(path.endsWith)) return null;
    return entity;
  }, recursive: true);

  /// [dir]'s entities [keep] accepts, sorted by path; an unreadable folder is
  /// one line in [issues] and reads as empty.
  List<T> _list<T extends FileSystemEntity>(
    String dir,
    List<String> issues,
    T? Function(FileSystemEntity entity) keep, {
    bool recursive = false,
  }) {
    final directory = fs.directory(dir);
    if (!directory.existsSync()) return const [];
    final out = <T>[];
    try {
      for (final entity in directory.listSync(
        recursive: recursive,
        followLinks: false,
      )) {
        final kept = keep(entity);
        if (kept != null) out.add(kept);
      }
    } catch (e) {
      issues.add("could not list ${p.basename(dir)}: $e");
    }
    out.sort((a, b) => a.path.compareTo(b.path));
    return out;
  }

  /// The text at [path], or null where it is not there or will not read. Only
  /// a regular file is read: a link inside a tool's folder could point
  /// anywhere.
  Future<String?> text(String path, {required List<String> issues}) async {
    try {
      if (!_isFile(path)) return null;
      return utf8.decode(
        await fs.file(path).readAsBytes(),
        allowMalformed: true,
      );
    } catch (e) {
      issues.add("could not read ${p.basename(path)}: $e");
      return null;
    }
  }

  bool _isFile(String path) {
    try {
      return fs.typeSync(path, followLinks: false) == FileSystemEntityType.file;
    } catch (_) {
      return false;
    }
  }

  /// [path] read as JSON, or null where it is not there, not JSON or an error.
  /// An empty file is none of those: a tool that writes no settings yet leaves
  /// one.
  Future<Object?> json(String path, {required List<String> issues}) async {
    final raw = await text(path, issues: issues);
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      return jsonDecode(raw);
    } catch (_) {
      issues.add("${p.basename(path)} is not JSON");
      return null;
    }
  }

  /// [path] read as a JSON-lines log: each line that parses as an object is
  /// kept, one that does not is one line in [issues]. A `.jsonl.zst` is
  /// decompressed here.
  Future<List<Map<String, dynamic>>> jsonl(
    String path, {
    required List<String> issues,
  }) async {
    final String raw;
    if (path.endsWith(".zst")) {
      try {
        if (!_isFile(path)) return const [];
        final bytes = ZstdDecoder().decodeBytes(
          await fs.file(path).readAsBytes(),
          verify: true,
          throwOnError: true,
        );
        raw = utf8.decode(bytes, allowMalformed: true);
      } catch (e) {
        issues.add("could not decompress ${p.basename(path)}: $e");
        return const [];
      }
    } else {
      final contents = await text(path, issues: issues);
      if (contents == null) return const [];
      raw = contents;
    }
    final out = <Map<String, dynamic>>[];
    var bad = 0;
    for (final line in const LineSplitter().convert(raw)) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is Map) {
          out.add(Map<String, dynamic>.from(decoded));
        } else {
          bad++;
        }
      } catch (_) {
        bad++;
      }
    }
    if (bad > 0) issues.add("${p.basename(path)}: $bad line(s) skipped");
    return out;
  }
}
