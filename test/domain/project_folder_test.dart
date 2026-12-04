import "dart:io";

import "package:entoli_core/model/agent_backend.dart" show StandingPermissions;
import "package:entoli_core/model/project_folder.dart";
import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;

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
}
