import "dart:io";

import "package:entoli_core/model/agent_backend.dart" show StandingPermissions;
import "package:entoli_core/model/project_folder.dart";
import "package:entoli_core/model/shell.dart" show ShellResult;
import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;

import "../data/builtin/builtin_fakes.dart" show FakeShell;
import "../harness.dart";

void main() {
  const fs = LocalFileSystem();

  group("ProjectFolder", () {
    test("a checkout grants itself alone", () {
      final dir = tempDir().path;
      Directory(p.join(dir, ".git")).createSync();
      final folder = ProjectFolder(fs, dir);
      expect(folder.isGitRepository, isTrue);
      expect(folder.writableDirs, [dir]);
    });

    test("a worktree grants the repository's git directory too", () {
      final root = tempDir().path;
      final common = p.join(root, "main", ".git");
      final own = p.join(common, "worktrees", "wt");
      Directory(own).createSync(recursive: true);
      File(p.join(own, "commondir")).writeAsStringSync("../..\n");
      final dir = p.join(root, "wt");
      Directory(dir).createSync();
      File(p.join(dir, ".git")).writeAsStringSync("gitdir: $own\n");

      expect(ProjectFolder(fs, dir).writableDirs, [dir, common]);
    });

    test("a plain folder is no repository", () {
      final dir = tempDir().path;
      final folder = ProjectFolder(fs, dir);
      expect(folder.isGitRepository, isFalse);
      expect(folder.writableDirs, [dir]);
    });
  });

  test("a policy that stops granting the folder stops naming it", () {
    const policy = StandingPermissions(
      writableDirs: ["/src/app"],
      projectFolder: "/src/app",
    );
    expect(policy.copyWith(writableDirs: ["/x"]).projectFolder, isNull);
    expect(policy.copyWith(permissions: []).projectFolder, "/src/app");
  });

  group("WorktreeReaper", () {
    // Real git: what is pinned is what git does with the commands sent.
    ShellResult sh(String command) {
      final r = Process.runSync("/bin/sh", ["-c", command]);
      return ShellResult(
        returnCode: r.exitCode,
        output: "${r.stdout}${r.stderr}",
      );
    }

    late String repo;
    late String workspace;
    setUp(() {
      final root = tempDir().path;
      repo = p.join(root, "repo");
      workspace = p.join(root, "chats", "c1");
      Directory(workspace).createSync(recursive: true);
      final init = sh(
        "git init -q $repo && git -C $repo -c user.name=t -c user.email=t@t "
        "commit -q --allow-empty -m init",
      );
      expect(init.returnCode, 0, reason: init.output);
    });

    List<String> worktrees() => [
      for (final line in sh(
        "git -C $repo worktree list --porcelain",
      ).output.split("\n"))
        if (line.startsWith("worktree ")) p.basename(line.substring(9)),
    ];

    test(
      "removes the chat's worktree, dirty or not, and keeps its branch",
      () async {
        sh("git -C $repo worktree add -q $workspace/worktree -b entoli/c1");
        File(p.join(workspace, "worktree", "wip.txt")).writeAsStringSync("x");
        final elsewhere = p.join(p.dirname(repo), "mine");
        sh("git -C $repo worktree add -q $elsewhere -b mine");

        await WorktreeReaper(FakeShell(sh), fs).reap(repo, under: workspace);

        expect(worktrees(), unorderedEquals(["repo", "mine"]));
        expect(sh("git -C $repo branch --list entoli/c1").output, isNotEmpty);
      },
    );

    test(
      "removes a locked one, and one failure stops none of the rest",
      () async {
        sh("git -C $repo worktree add -q $workspace/a -b entoli/a");
        sh("git -C $repo worktree lock $workspace/a");
        sh("git -C $repo worktree add -q $workspace/b -b entoli/b");
        ShellResult failingB(String command) => command.contains("/b'")
            ? const ShellResult(returnCode: 1, output: "no")
            : sh(command);

        await expectLater(
          WorktreeReaper(FakeShell(failingB), fs).reap(repo, under: workspace),
          throwsStateError,
        );
        expect(worktrees(), unorderedEquals(["repo", "b"]));
      },
    );

    test("leaves a folder that is no repository alone", () async {
      final shell = FakeShell(sh);
      await WorktreeReaper(shell, fs).reap(workspace, under: workspace);
      expect(shell.ran, isEmpty);
    });
  });
}
