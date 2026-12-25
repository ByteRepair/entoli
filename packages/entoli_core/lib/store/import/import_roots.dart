import "package:file/file.dart";
import "package:path/path.dart" as p;

/// Finds the folders the import sources read, and refuses every path that is
/// not one of them: only a tool's own root and project folders a tool recorded
/// are ever listed, and never Entoli's data or cache directory, the home
/// directory itself or the filesystem's root.
class ImportRoots {
  ImportRoots(this.fs, this.home, {this.excluded = const []});

  final FileSystem fs;
  final String home;

  /// Folders no import may read — Entoli's data directory and cache.
  final List<String> excluded;

  /// The folder [relative] under the home directory, if it is there and may be
  /// read; null where the tool is not installed or the folder is refused.
  String? underHome(String relative) {
    if (home.isEmpty) return null;
    return allowed(p.join(home, relative));
  }

  /// [path] as it is where it is a directory this import may read; null
  /// otherwise.
  String? allowed(String path) {
    final normalized = _allowedPath(path);
    if (normalized == null) return null;
    try {
      if (fs.typeSync(normalized) != FileSystemEntityType.directory) {
        return null;
      }
    } catch (_) {
      return null;
    }
    return normalized;
  }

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
    if (home.isNotEmpty && p.equals(normalized, p.normalize(home))) return null;
    for (final other in excluded) {
      if (other.trim().isEmpty) continue;
      if (_overlaps(normalized, p.normalize(other))) return null;
    }
    return normalized;
  }

  static bool _overlaps(String a, String b) =>
      a == b || p.isWithin(a, b) || p.isWithin(b, a);
}
