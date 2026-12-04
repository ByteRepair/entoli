import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/project_folder.dart";
import "package:entoli_core/model/shell.dart" show Shell, shellQuoted;
import "package:entoli_core/model/worktree.dart";
import "package:file/file.dart";

/// [ProjectFolders] where commands run on the host: the folder is read off
/// this machine's disk, and the worktrees are kept through git run on
/// [_shell]. Best effort: each failure is logged, and none holds back a move
/// or a delete.
final class HostProjectFolders implements ProjectFolders {
  const HostProjectFolders(this._shell, this._fs);

  final Shell _shell;
  final FileSystem _fs;

  static const _timeout = Duration(seconds: 30);

  @override
  bool get offered => true;

  @override
  ProjectFolder? of(String? path) => ProjectFolder.resolve(_fs, path);

  @override
  Future<void> repair({required String under}) async {
    for (final worktree in await Worktree.under(_fs, under)) {
      await _git(worktree, "repair", under);
    }
  }

  @override
  Future<void> reap({required String under}) async {
    for (final worktree in await Worktree.under(_fs, under)) {
      // A worktree moved before git was told is removable only once
      // repaired. `--force` twice: once for changes, again for a lock.
      await _git(worktree, "repair", under);
      if (await _git(worktree, "remove --force --force", under)) continue;
      try {
        worktree.forget();
      } on FileSystemException catch (e) {
        logFailure("worktrees", "could not forget ${worktree.path}", e);
      }
    }
  }

  /// Whether `git worktree <subcommand>` succeeded on [worktree]. Run from
  /// the repository's git directory: `--git-dir` alone takes the working
  /// directory for the main worktree.
  Future<bool> _git(
    Worktree worktree,
    String subcommand,
    String workspace,
  ) async {
    final command =
        "git --git-dir=${shellQuoted(worktree.repository)} "
        "worktree $subcommand ${shellQuoted(worktree.path)}";
    try {
      final result = await _shell
          .start(
            command,
            cwd: worktree.repository,
            home: workspace,
            timeout: _timeout,
            oneShot: true,
          )
          .result;
      if (result.returnCode == 0) return true;
      logFailure(
        "worktrees",
        "$subcommand ${worktree.path}: "
            "${result.exceptionInfo ?? result.output.trim()}",
      );
    } on Object catch (e) {
      logFailure("worktrees", "$subcommand ${worktree.path}", e);
    }
    return false;
  }
}
