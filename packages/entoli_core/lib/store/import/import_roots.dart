import "package:file/file.dart";
import "package:path/path.dart" as p;

import "../../model/import/import_context.dart";
import "../../model/shell.dart" show pathsOverlap, realPath;

/// Finds the folders the import sources read, and refuses every path that is
/// not one of them: only a tool's own root and project folders a tool recorded
/// are ever listed, and never Entoli's data or cache directory, the home
/// directory itself or the filesystem's root.
class ImportRoots {
  ImportRoots(
    this.fs,
    this.home, {
    this.excluded = const [],
    this.toolDirs = const [],
    this.issues,
  });

  /// The roots of a run: the machine's filesystem and home, the folders no
  /// import may read, the folders the tools keep for themselves, and where a
  /// stat that threw is reported.
  factory ImportRoots.of(ImportContext context, {List<String>? issues}) =>
      ImportRoots(
        context.fs,
        context.home,
        excluded: context.excludedRoots,
        toolDirs: _toolDirsOf(context),
        issues: issues,
      );

  /// Where the tools keep their own data under the home directory.
  static const _toolDirNames = [
    ".claude",
    ".codex",
    ".t3",
    // Both the app's and the CLI's Antigravity stores live under it, as does
    // Gemini CLI's; no project of another tool lives inside it.
    ".gemini",
    // Claude Desktop's stores, where a session started with "No folder" runs
    // in a scratch workspace the app created.
    "Library/Application Support/Claude",
    "Library/Application Support/Claude-3p",
    ".config/Claude",
    "AppData/Roaming/Claude",
  ];

  static List<String> _toolDirsOf(ImportContext context) => [
    if (context.home.isNotEmpty)
      for (final name in _toolDirNames) p.join(context.home, name),
    if (context.env["CODEX_HOME"]?.trim() case final relocates?
        when relocates.isNotEmpty && p.isAbsolute(relocates))
      p.normalize(relocates),
  ];

  final FileSystem fs;
  final String home;

  /// Folders no import may read — Entoli's data directory and cache.
  final List<String> excluded;

  /// The folders each tool keeps for itself: a project folder inside one is
  /// that tool's data or scratch, never a project of the user's. T3Code's
  /// scratch worktrees under `~/.t3/scratch` and Claude Desktop's scratch
  /// workspaces are the reason this exists.
  final List<String> toolDirs;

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

  /// What [projectFolder] has already answered this run.
  final _projects = <String, String?>{};

  /// Each tool directory where symlinks lead, resolved once.
  late final _resolvedToolDirs = [
    for (final dir in toolDirs) realPath(fs, p.normalize(dir)),
  ];

  /// [path] as a project folder this import may read: a directory this import
  /// may read and that is not inside any tool's own [toolDirs], by name or
  /// where its links lead.
  String? projectFolder(String path) => _projects.putIfAbsent(path, () {
    final normalized = allowed(path);
    if (normalized == null) return null;
    final resolved = realPath(fs, normalized);
    if (home.isNotEmpty) {
      final homeFolder = p.normalize(home);
      final resolvedHome = realPath(fs, homeFolder);
      // A link back to the home directory or one of its ancestors is refused
      // as the home directory itself is.
      bool ancestorOfHome(String root) =>
          p.isWithin(resolved, root) || p.equals(resolved, root);
      if (ancestorOfHome(homeFolder) || ancestorOfHome(resolvedHome)) {
        return null;
      }
    }
    for (final dir in _resolvedToolDirs) {
      if (p.isWithin(dir, resolved) || p.equals(dir, resolved)) return null;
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
    if (home.isNotEmpty &&
        (p.isWithin(normalized, p.normalize(home)) ||
            p.equals(normalized, p.normalize(home)))) {
      return null;
    }
    for (final other in excluded) {
      if (other.trim().isEmpty) continue;
      if (pathsOverlap(fs, normalized, p.normalize(other))) return null;
    }
    return normalized;
  }
}
