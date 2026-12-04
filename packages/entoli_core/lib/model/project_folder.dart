import "package:file/file.dart";
import "package:path/path.dart" as p;

/// The machine folder a project's work is in, the user's own checkout. See
/// "Project folder" in `lib/ui/settings/AGENTS.md`.
class ProjectFolder {
  const ProjectFolder(this._fs, this.path);

  final FileSystem _fs;
  final String path;

  String get _dotGit => p.join(path, ".git");

  /// Whether [path] is a repository's top level: a `.git` directory for a
  /// checkout, a `.git` file for a worktree.
  bool get isGitRepository =>
      _fs.typeSync(_dotGit, followLinks: false) !=
      FileSystemEntityType.notFound;

  /// The repository's shared git directory where [path] is itself a
  /// worktree, so lives outside it; null for a checkout, whose `.git` is
  /// inside [path] already, or no repository.
  String? get outsideGitDir {
    final dotGit = _fs.file(_dotGit);
    if (!dotGit.existsSync()) return null;
    final line = dotGit.readAsStringSync().trim();
    if (!line.startsWith("gitdir:")) return null;
    final gitDir = p.normalize(
      p.join(path, line.substring("gitdir:".length).trim()),
    );
    final common = _fs.file(p.join(gitDir, "commondir"));
    final dir = common.existsSync()
        ? p.normalize(p.join(gitDir, common.readAsStringSync().trim()))
        : gitDir;
    return p.isWithin(path, dir) ? null : dir;
  }

  /// What a turn may write to for this folder: the folder, and the git
  /// directory a worktree's commits land in.
  List<String> get writableDirs => [path, ?outsideGitDir];
}
