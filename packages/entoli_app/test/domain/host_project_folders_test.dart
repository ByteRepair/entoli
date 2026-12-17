import "dart:io";

import "package:entoli_core/model/shell.dart" show ShellResult;
import "package:entoli_shell/host_project_folders.dart";
import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;

import "../data/builtin/builtin_fakes.dart" show FakeShell;
import "../git_repo.dart";
import "../harness.dart";

/// Real git: what is pinned is what git does with the commands sent.
void main() {
  const fs = LocalFileSystem();

  ShellResult sh(String command, {String? cwd}) {
    final r = Process.runSync("/bin/sh", [
      "-c",
      command,
    ], workingDirectory: cwd);
    return ShellResult(
      returnCode: r.exitCode,
      output: "${r.stdout}${r.stderr}",
    );
  }

  /// A shell running each command where it was started, unless [refuse]
  /// names it.
  FakeShell git({bool Function(String command)? refuse}) {
    late final FakeShell shell;
    shell = FakeShell(
      (command) => refuse?.call(command) ?? false
          ? const ShellResult(returnCode: 1, output: "refused")
          : sh(command, cwd: shell.cwds.last),
    );
    return shell;
  }

  late String root;
  late GitRepo repo;
  late String workspace;
  setUp(() {
    root = tempDir().path;
    repo = GitRepo(p.join(root, "repo"));
    workspace = p.join(root, "chats", "c1");
    Directory(workspace).createSync(recursive: true);
  });

  /// The worktrees git lists, by directory name, the main one included.
  List<String> listed() => [
    for (final line
        in repo.git(["worktree", "list", "--porcelain"]).split("\n"))
      if (line.startsWith("worktree ")) p.basename(line.substring(9)),
  ];

  test("reaps every worktree under a workspace, dirty, locked or deep, and "
      "keeps their branches", () async {
    repo.addWorktree("$workspace/worktree", "entoli/a");
    File(p.join(workspace, "worktree", "wip.txt")).writeAsStringSync("x");
    repo.addWorktree("$workspace/deep/down/locked", "entoli/b");
    sh("git -C ${repo.path} worktree lock $workspace/deep/down/locked");
    repo.addWorktree(p.join(root, "mine"), "mine");

    await HostProjectFolders(git(), fs).reap(under: workspace);

    expect(listed(), unorderedEquals(["repo", "mine"]));
    expect(
      sh("git -C ${repo.path} branch --list 'entoli/*'").output,
      contains("a"),
    );
  });

  test(
    "a moved workspace is repaired, so a prune keeps its worktree",
    () async {
      repo.addWorktree("$workspace/worktree", "entoli/a");
      final moved = p.join(root, "other", "c1");
      Directory(p.dirname(moved)).createSync();
      Directory(workspace).renameSync(moved);

      await HostProjectFolders(git(), fs).repair(under: moved);
      sh("git -C ${repo.path} worktree prune");

      expect(listed(), unorderedEquals(["repo", "worktree"]));
      expect(sh("git -C $moved/worktree status").returnCode, 0);
    },
  );

  test("one moved without a repair is still reaped", () async {
    repo.addWorktree("$workspace/worktree", "entoli/a");
    final moved = p.join(root, "other", "c1");
    Directory(p.dirname(moved)).createSync();
    Directory(workspace).renameSync(moved);

    await HostProjectFolders(git(), fs).reap(under: moved);

    expect(listed(), ["repo"]);
  });

  test("a remove git refuses still frees the branch", () async {
    repo.addWorktree("$workspace/worktree", "entoli/a");
    final shell = git(refuse: (command) => command.contains(" remove "));

    await HostProjectFolders(shell, fs).reap(under: workspace);

    expect(listed(), ["repo"]);
    expect(sh("git -C ${repo.path} branch -D entoli/a").returnCode, 0);
  });

  test("leaves the user's own stale worktree and a submodule alone", () async {
    final mine = p.join(root, "mine");
    repo.addWorktree(mine, "mine");
    Directory(mine).deleteSync(recursive: true);
    final module = p.join(repo.path, ".git", "modules", "sub");
    Directory(module).createSync(recursive: true);
    Directory(p.join(workspace, "sub")).createSync();
    File(p.join(workspace, "sub", ".git")).writeAsStringSync("gitdir: $module");
    final shell = git();

    await HostProjectFolders(shell, fs).reap(under: workspace);

    expect(shell.ran, isEmpty);
    expect(listed(), unorderedEquals(["repo", "mine"]));
    expect(Directory(module).existsSync(), isTrue);
  });

  test("workspaces reaped at once each lose their own", () async {
    final other = p.join(root, "chats", "c2");
    repo.addWorktree("$workspace/worktree", "entoli/a");
    repo.addWorktree("$other/worktree", "entoli/b");

    await Future.wait([
      HostProjectFolders(git(), fs).reap(under: workspace),
      HostProjectFolders(git(), fs).reap(under: other),
    ]);

    expect(listed(), ["repo"]);
  });
}
