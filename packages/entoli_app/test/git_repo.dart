import "dart:io";

import "package:flutter_test/flutter_test.dart";

/// A real repository with one commit, made at [path].
class GitRepo {
  GitRepo(this.path) {
    Directory(path).createSync(recursive: true);
    git(["init", "-q"]);
    git([
      ...["-c", "user.name=t", "-c", "user.email=t@t"],
      ...["commit", "-q", "--allow-empty", "-m", "init"],
    ]);
  }

  final String path;

  /// What git prints for [arguments], run in [from] or else the repository.
  String git(List<String> arguments, {String? from}) {
    final result = Process.runSync("git", ["-C", from ?? path, ...arguments]);
    expect(result.exitCode, 0, reason: "${result.stderr}");
    return "${result.stdout}".trim();
  }

  void addWorktree(String path, String branch) =>
      git(["worktree", "add", "-q", path, "-b", branch]);
}
