import "package:file/file.dart";
import "package:path/path.dart" as p;

import "git_link.dart";
import "log.dart";
import "shell.dart" show realPath;

/// A linked worktree found in a workspace. Its `.git` file names the
/// repository it belongs to, so nothing else records which chat made it.
final class Worktree {
  const Worktree._(this._fs, this.path, this._link);

  final FileSystem _fs;
  final String path;
  final GitLink _link;

  /// The git directory of the repository this is a worktree of.
  String get repository => _link.commonDir;

  /// Every worktree at or below [dir]. Links, `.git` directories and the
  /// worktrees' own checkouts are not looked in, nor is anything more than
  /// [maxDepth] directories down, where one is given.
  static Future<List<Worktree>> under(
    FileSystem fs,
    String dir, {
    int? maxDepth,
  }) async {
    final found = <Worktree>[];
    Future<void> walk(Directory at, int depth) async {
      final link = GitLink.read(fs, p.join(at.path, ".git"));
      if (link != null && link.isWorktree) {
        found.add(Worktree._(fs, at.path, link));
        return;
      }
      if (depth == maxDepth) return;
      try {
        await for (final entry in at.list(followLinks: false)) {
          if (entry is Directory && p.basename(entry.path) != ".git") {
            await walk(entry, depth + 1);
          }
        }
      } on FileSystemException catch (e) {
        logFailure("worktrees", "could not look in ${at.path}", e);
      }
    }

    final root = fs.directory(dir);
    if (root.existsSync()) await walk(root, 0);
    return found;
  }

  /// Deletes this worktree's entry in its repository, which is what
  /// `git worktree prune` does for one. Only where the entry names this
  /// directory or one that is gone: a full prune would also take the user's
  /// own stale worktrees.
  void forget() {
    final fs = _fs;
    final named = fs.file(p.join(_link.adminDir, "gitdir"));
    if (!named.existsSync()) return;
    final target = named.readAsStringSync().trim();
    final ours = p.join(path, ".git");
    final gone = fs.typeSync(target) == FileSystemEntityType.notFound;
    if (!gone && !p.equals(realPath(fs, target), realPath(fs, ours))) return;
    fs.directory(_link.adminDir).deleteSync(recursive: true);
  }
}
