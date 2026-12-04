import "package:file/file.dart";
import "package:path/path.dart" as p;

import "shell.dart"
    show Shell, isRepositoryRoot, realPath, repositoryGitDir, shellQuoted;

/// The machine folder a project's work is in, the user's own checkout. See
/// "Project folder" in `lib/ui/settings/AGENTS.md`.
class ProjectFolder {
  const ProjectFolder(this._fs, this.path);

  final FileSystem _fs;
  final String path;

  bool get isGitRepository => isRepositoryRoot(_fs, path);

  /// The repository's shared git directory where [path] is itself a
  /// worktree, so lives outside it; null for a checkout, whose `.git` is
  /// inside [path] already, or no repository.
  String? get outsideGitDir {
    final dir = repositoryGitDir(_fs, path);
    return dir == null || p.isWithin(path, dir) ? null : dir;
  }

  /// What a turn may write to for this folder: the folder, and the git
  /// directory a worktree's commits land in.
  List<String> get writableDirs => [path, ?outsideGitDir];
}

/// Removes the worktrees chats made of a project folder when the workspace
/// they sit in is deleted. Found by asking git, so nothing records which chat
/// made which. Branches are kept, so committed work outlives the chat.
class WorktreeReaper {
  const WorktreeReaper(this._shell, this._fs);

  final Shell _shell;
  final FileSystem _fs;

  static const _timeout = Duration(seconds: 30);

  /// Force-removes every worktree of [folder] under [under]. Run before
  /// [under] is deleted: a worktree whose directory is gone is no longer
  /// git's to remove, only to prune, and pruning would reach the user's own.
  Future<void> reap(String folder, {required String under}) async {
    if (!isRepositoryRoot(_fs, folder)) return;
    // Git answers with resolved paths, `/`-separated even on Windows; a
    // workspace may sit behind a symlink.
    final roots = {under, realPath(_fs, under)};
    bool inside(String path) =>
        roots.any((root) => p.equals(root, path) || p.isWithin(root, path));
    final git = "git -C ${shellQuoted(folder)} worktree";
    final listed = await _run("$git list --porcelain", folder);
    final failures = <Object>[];
    for (final line in listed.split("\n")) {
      if (!line.startsWith("worktree ")) continue;
      final path = line.substring("worktree ".length).trimRight();
      if (!inside(path)) continue;
      // Twice: once for local changes, again for a locked worktree.
      try {
        await _run("$git remove --force --force ${shellQuoted(path)}", folder);
      } catch (e) {
        failures.add(e);
      }
    }
    if (failures.isNotEmpty) throw StateError(failures.join("\n"));
  }

  Future<String> _run(String command, String folder) async {
    final result = await _shell
        .start(
          command,
          cwd: folder,
          home: folder,
          timeout: _timeout,
          oneShot: true,
        )
        .result;
    if (result.returnCode != 0) {
      throw StateError("$command: ${result.exceptionInfo ?? result.output}");
    }
    return result.output;
  }
}
