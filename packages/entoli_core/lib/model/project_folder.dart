import "package:file/file.dart";
import "package:path/path.dart" as p;

import "shell.dart" show Shell, isRepositoryRoot, repositoryGitDir;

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
    if (!isRepositoryRoot(fs, path)) return PlainFolder(path);
    final gitDir = repositoryGitDir(fs, path);
    return RepositoryFolder(
      path,
      outsideGitDir: gitDir == null || p.isWithin(path, gitDir) ? null : gitDir,
    );
  }
}

/// A project's folder as this machine's commands reach it: none where they
/// run in a guest, which sees no host path.
final class ProjectFolders {
  const ProjectFolders(this._fs, [this._shell]);

  final FileSystem _fs;

  /// Null in a test with no shell, where commands run on the host.
  final Shell? _shell;

  ProjectFolder? of(String? path) =>
      _shell?.guestRoot == null ? ProjectFolder.resolve(_fs, path) : null;
}

/// A folder that is no repository, worked on in place.
final class PlainFolder extends ProjectFolder {
  const PlainFolder(super.path);

  @override
  List<String> get writableDirs => [path];
}

/// A git repository, worked on in a worktree of each chat's own.
final class RepositoryFolder extends ProjectFolder {
  const RepositoryFolder(super.path, {this.outsideGitDir});

  /// The repository's git directory where [path] is itself a worktree, so
  /// lives outside it; null for a checkout, whose `.git` is inside.
  final String? outsideGitDir;

  /// The folder, and the git directory a worktree's commits land in.
  @override
  List<String> get writableDirs => [path, ?outsideGitDir];
}
