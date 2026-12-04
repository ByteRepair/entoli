import "package:file/file.dart";
import "package:path/path.dart" as p;

import "shell.dart" show isRepositoryRoot, repositoryGitDir;

/// The machine folder a project's work is in, usually the user's own
/// checkout. See "Project folder" in `lib/ui/settings/AGENTS.md`.
sealed class ProjectFolder {
  const ProjectFolder(this.path);

  final String path;

  /// What a turn may write to for this folder.
  List<String> get writableDirs;

  /// The folder at [path]; null where none is set or this machine has no
  /// directory there, as with a path synced or restored from another.
  static ProjectFolder? resolve(FileSystem fs, String? path) {
    if (path == null || !fs.isDirectorySync(path)) return null;
    return isRepositoryRoot(fs, path)
        ? RepositoryFolder(path, gitDir: repositoryGitDir(fs, path))
        : PlainFolder(path);
  }
}

/// A folder that is no repository, worked on in place.
final class PlainFolder extends ProjectFolder {
  const PlainFolder(super.path);

  @override
  List<String> get writableDirs => [path];
}

/// A git repository, worked on in a worktree of each chat's own.
final class RepositoryFolder extends ProjectFolder {
  const RepositoryFolder(super.path, {this._gitDir});

  final String? _gitDir;

  /// The repository's git directory where [path] is itself a worktree, so
  /// lives outside it; null for a checkout, whose `.git` is inside.
  String? get outsideGitDir {
    final dir = _gitDir;
    return dir == null || p.isWithin(path, dir) ? null : dir;
  }

  /// The folder, and the git directory a worktree's commits land in.
  @override
  List<String> get writableDirs => [path, ?outsideGitDir];
}
