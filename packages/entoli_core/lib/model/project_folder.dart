import "package:file/file.dart";
import "package:path/path.dart" as p;

import "git_link.dart" show isRepositoryRoot, repositoryGitDir;

/// The machine folder a project's work is in, usually the user's own checkout.
/// See "Project folder" in `packages/entoli_app/lib/ui/settings/AGENTS.md`.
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

/// What a machine's commands can do with a project's folder: reach it, and
/// keep the worktrees chats make of it in step with their workspaces. A shell
/// driver whose commands run on the host supplies one; every other shell has
/// [ProjectFolders.none].
abstract interface class ProjectFolders {
  const factory ProjectFolders.none() = _NoProjectFolders;

  /// Whether a project can have a folder here at all.
  bool get offered;

  /// The folder set at [path], where these commands reach one.
  ProjectFolder? of(String? path);

  /// Points each repository at its worktrees under [under], after a move.
  /// Left alone, git would take a moved one for stale, and a prune or a
  /// `git gc` would drop it.
  Future<void> repair({required String under});

  /// Force-removes every worktree under [under], uncommitted changes and
  /// all, keeping its branch. Run before [under] is deleted.
  Future<void> reap({required String under});
}

final class _NoProjectFolders implements ProjectFolders {
  const _NoProjectFolders();

  @override
  bool get offered => false;

  @override
  ProjectFolder? of(String? path) => null;

  @override
  Future<void> repair({required String under}) async {}

  @override
  Future<void> reap({required String under}) async {}
}
