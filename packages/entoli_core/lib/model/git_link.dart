import "package:file/file.dart";
import "package:path/path.dart" as p;

/// What a `.git` file points at — a linked worktree's entry in its repository,
/// or a submodule's git directory — read from the files git leaves rather than
/// by running git.
final class GitLink {
  const GitLink._(this.adminDir, this.commonDir);

  /// The directory the `gitdir:` line names: a worktree's own entry,
  /// `<commonDir>/worktrees/<name>`, or a submodule's git directory.
  final String adminDir;

  /// The repository's git directory, which commits land in: [adminDir]'s
  /// `commondir`, or [adminDir] itself where it has none.
  final String commonDir;

  bool get isWorktree => p.isWithin(p.join(commonDir, "worktrees"), adminDir);

  static GitLink? read(FileSystem fs, String dotGit) {
    if (fs.typeSync(dotGit, followLinks: false) != FileSystemEntityType.file) {
      return null;
    }
    try {
      final line = fs
          .file(dotGit)
          .readAsLinesSync()
          .firstWhere((l) => l.startsWith("gitdir:"));
      final admin = p.normalize(
        p.join(p.dirname(dotGit), line.substring("gitdir:".length).trim()),
      );
      final common = fs.file(p.join(admin, "commondir"));
      return GitLink._(
        admin,
        common.existsSync()
            ? p.normalize(p.join(admin, common.readAsStringSync().trim()))
            : admin,
      );
    } on Object {
      return null;
    }
  }
}

/// Whether [dir] holds a `.git`: a directory for a checkout, a file for a
/// worktree.
bool isRepositoryRoot(FileSystem fs, String dir) =>
    fs.typeSync(p.join(dir, ".git"), followLinks: false) !=
    FileSystemEntityType.notFound;

/// The git directory of the repository whose top level is [root]; a worktree's
/// commits land in the repository's, not in its own `.git`.
String? repositoryGitDir(FileSystem fs, String root) {
  final dotGit = p.join(root, ".git");
  return fs.typeSync(dotGit, followLinks: false) ==
          FileSystemEntityType.directory
      ? dotGit
      : GitLink.read(fs, dotGit)?.commonDir;
}
