import "package:file/file.dart";
import "package:path/path.dart" as p;

import "../../model/import/import_context.dart";
import "../../model/shell.dart" show pathInside, pathsOverlap;

/// Finds the folders the import sources read, and refuses every path that is
/// not one of them: only a tool's own root and project folders a tool recorded
/// are ever listed, and never Entoli's data or cache directory, the home
/// directory itself or the filesystem's root.
class ImportRoots {
  ImportRoots(this.fs, this.home, {this.excluded = const [], this.issues});

  /// The roots of a run: the machine's filesystem and home, the folders no
  /// import may read, and where a stat that threw is reported.
  factory ImportRoots.of(ImportContext context, {List<String>? issues}) =>
      ImportRoots(
        context.fs,
        context.home,
        excluded: context.excludedRoots,
        issues: issues,
      );

  final FileSystem fs;
  final String home;

  /// Folders no import may read — Entoli's data directory and cache.
  final List<String> excluded;

  /// Where a folder that could not be stat'ed is reported, so a root that
  /// threw is a read failure and not a tool that is not installed.
  final List<String>? issues;

  /// The folder [relative] under the home directory, if it is there and may be
  /// read; null where the tool is not installed or the folder is refused.
  String? underHome(String relative) {
    if (home.isEmpty) return null;
    return allowed(p.join(home, relative));
  }

  /// What [allowed] has already answered this run: the same handful of
  /// folders come up once per conversation.
  final _allowed = <String, String?>{};

  /// [path] as it is where it is a directory this import may read; null
  /// otherwise.
  String? allowed(String path) => _allowed.putIfAbsent(path, () {
    final normalized = _allowedPath(path);
    if (normalized == null) return null;
    try {
      if (fs.typeSync(normalized) != FileSystemEntityType.directory) {
        return null;
      }
    } catch (e) {
      issues?.add("could not read $normalized: $e");
      return null;
    }
    return normalized;
  });

  /// Whether [path] is a file this import may read: absolute, and not under
  /// any [excluded] folder. For a file a tool keeps beside its root, such as
  /// `~/.claude.json`.
  bool mayRead(String path) => _allowedPath(path) != null;

  String? _allowedPath(String path) {
    if (path.trim().isEmpty) return null;
    final normalized = p.normalize(path);
    if (!p.isAbsolute(normalized)) return null;
    // The root and the home directory itself are never imported from, only
    // the folders under them a tool names.
    if (p.dirname(normalized) == normalized) return null;
    if (home.isNotEmpty && pathInside(p.normalize(home), normalized)) {
      return null;
    }
    for (final other in excluded) {
      if (other.trim().isEmpty) continue;
      if (pathsOverlap(fs, normalized, p.normalize(other))) return null;
    }
    return normalized;
  }
}
