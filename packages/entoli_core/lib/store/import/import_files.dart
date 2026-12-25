import "dart:convert";

import "package:archive/archive.dart" show ZstdDecoder;
import "package:file/file.dart";
import "package:path/path.dart" as p;

/// Reading the files an import source finds: the tolerant readers every source
/// shares, composed in rather than copied. A file that will not read, or a
/// line that is not JSON, is one line in [issues] and never a throw.
class ImportFiles {
  ImportFiles(this.fs);

  final FileSystem fs;

  /// The directories directly under [dir], sorted; empty where it is not
  /// there or cannot be listed.
  List<Directory> dirsIn(String dir) {
    final directory = fs.directory(dir);
    if (!directory.existsSync()) return const [];
    final out = <Directory>[];
    try {
      for (final entity in directory.listSync(followLinks: false)) {
        if (entity is Directory) out.add(entity);
      }
    } catch (_) {
      // An unreadable folder reads as empty.
    }
    out.sort((a, b) => a.path.compareTo(b.path));
    return out;
  }

  /// The files directly under [dir] whose name ends with [suffix], sorted.
  List<File> filesIn(String dir, {String suffix = ""}) {
    final directory = fs.directory(dir);
    if (!directory.existsSync()) return const [];
    final out = <File>[];
    try {
      for (final entity in directory.listSync(followLinks: false)) {
        if (entity is File && entity.path.endsWith(suffix)) out.add(entity);
      }
    } catch (_) {
      // An unreadable folder reads as empty.
    }
    out.sort((a, b) => a.path.compareTo(b.path));
    return out;
  }

  /// Every file under [dir] whose name ends with [suffix], sorted; nothing
  /// where [dir] is not there.
  List<File> filesUnder(String dir, {required String suffix}) {
    final directory = fs.directory(dir);
    if (!directory.existsSync()) return const [];
    final out = <File>[];
    try {
      for (final entity in directory.listSync(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is File && entity.path.endsWith(suffix)) out.add(entity);
      }
    } catch (_) {
      // An unreadable folder reads as empty.
    }
    out.sort((a, b) => a.path.compareTo(b.path));
    return out;
  }

  /// The text at [path], or null where it is not there or will not read.
  Future<String?> text(String path, {List<String>? issues}) async {
    try {
      final file = fs.file(path);
      if (!file.existsSync()) return null;
      return await file.readAsString();
    } catch (e) {
      issues?.add("could not read ${p.basename(path)}: $e");
      return null;
    }
  }

  /// [path] read as JSON, or null where it is not there, not JSON or an error.
  Future<Object?> json(String path, List<String> issues) async {
    final raw = await text(path, issues: issues);
    if (raw == null) return null;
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
    String path,
    List<String> issues,
  ) async {
    final String raw;
    if (path.endsWith(".zst")) {
      try {
        final file = fs.file(path);
        if (!file.existsSync()) return const [];
        final bytes = ZstdDecoder().decodeBytes(await file.readAsBytes());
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
        if (decoded is Map<String, dynamic>) {
          out.add(decoded);
        } else if (decoded is Map) {
          out.add(Map<String, dynamic>.from(decoded));
        }
      } catch (_) {
        bad++;
      }
    }
    if (bad > 0) issues.add("${p.basename(path)}: $bad line(s) skipped");
    return out;
  }

  /// [path] as a UTF-8 string where it is there.
  String? syncText(String path) {
    try {
      final file = fs.file(path);
      if (!file.existsSync()) return null;
      return file.readAsStringSync();
    } catch (_) {
      return null;
    }
  }
}
