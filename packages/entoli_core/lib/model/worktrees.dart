import "package:file/file.dart";
import "package:path/path.dart" as p;

import "git_link.dart";
import "log.dart";
import "shell.dart" show Shell, realPath, shellQuoted;

/// A linked worktree found in a workspace. Its `.git` file names the
/// repository it belongs to, so nothing else records which chat made it.
final class Worktree {
  const Worktree._(this.path, this._link);

  final String path;
  final GitLink _link;

  /// The git directory of the repository this is a worktree of.
  String get repository => _link.commonDir;

  /// Every worktree at or below [dir], one inside another before it. All of
  /// [dir] is walked but `.git` directories and links: the delete after it
  /// walks all of it anyway, and a clone there may hold one.
  static Future<List<Worktree>> under(FileSystem fs, String dir) async {
    final found = <Worktree>[];
    Future<void> walk(Directory at) async {
      final link = GitLink.read(fs, p.join(at.path, ".git"));
      if (link != null && link.isWorktree) found.add(Worktree._(at.path, link));
      try {
        await for (final entry in at.list(followLinks: false)) {
          if (entry is Directory && p.basename(entry.path) != ".git") {
            await walk(entry);
          }
        }
      } on FileSystemException catch (e) {
        logFailure("worktrees", "could not look in ${at.path}", e);
      }
    }

    final root = fs.directory(dir);
    if (root.existsSync()) await walk(root);
    return found.reversed.toList();
  }

  /// Deletes this worktree's entry in its repository, which is what
  /// `git worktree prune` does for one. Only where the entry names this
  /// directory or one that is gone: a full prune would also take the user's
  /// own stale worktrees.
  void forget(FileSystem fs) {
    final named = fs.file(p.join(_link.adminDir, "gitdir"));
    if (!named.existsSync()) return;
    final target = named.readAsStringSync().trim();
    final ours = p.join(path, ".git");
    final gone = fs.typeSync(target) == FileSystemEntityType.notFound;
    if (!gone && !p.equals(realPath(fs, target), realPath(fs, ours))) return;
    fs.directory(_link.adminDir).deleteSync(recursive: true);
  }
}

/// What happens to the worktrees chats leave in their workspaces when a
/// workspace moves or is deleted. Best effort: each failure is logged, and
/// none holds back the move or the delete.
abstract interface class Worktrees {
  const factory Worktrees.none() = _NoWorktrees;

  /// Points each repository at its worktrees under [under], after a move.
  /// Left alone, git would take a moved one for stale, and a prune or a
  /// `git gc` would drop it.
  Future<void> repair({required String under});

  /// Force-removes every worktree under [under], uncommitted changes and
  /// all, keeping its branch. Run before [under] is deleted.
  Future<void> reap({required String under});
}

/// [Worktrees] through git, run on [Shell].
final class GitWorktrees implements Worktrees {
  const GitWorktrees(this._shell, this._fs);

  final Shell _shell;
  final FileSystem _fs;

  static const _timeout = Duration(seconds: 30);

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
        worktree.forget(_fs);
      } on FileSystemException catch (e) {
        logFailure("worktrees", "could not forget ${worktree.path}", e);
      }
    }
  }

  /// Whether `git worktree <subcommand>` succeeded on [worktree]. Run from
  /// the repository's git directory: `--git-dir` alone takes the working
  /// directory for the main worktree.
  Future<bool> _git(Worktree worktree, String subcommand, String home) async {
    final command =
        "git --git-dir=${shellQuoted(worktree.repository)} "
        "worktree $subcommand ${shellQuoted(worktree.path)}";
    try {
      final result = await _shell
          .start(
            command,
            cwd: worktree.repository,
            home: home,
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

final class _NoWorktrees implements Worktrees {
  const _NoWorktrees();

  @override
  Future<void> repair({required String under}) async {}

  @override
  Future<void> reap({required String under}) async {}
}
