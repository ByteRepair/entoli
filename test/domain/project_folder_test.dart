import "dart:io";

import "package:entoli_core/model/project_folder.dart";
import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;

import "../harness.dart";

void main() {
  const fs = LocalFileSystem();

  test("a checkout is a repository that grants itself alone", () {
    final dir = tempDir().path;
    Directory(p.join(dir, ".git")).createSync();
    final folder = ProjectFolder.resolve(fs, dir);
    expect(folder, isA<RepositoryFolder>());
    expect(folder!.writableDirs, [dir]);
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

    expect(ProjectFolder.resolve(fs, dir)!.writableDirs, [dir, common]);
  });

  test("a folder that is no repository is worked on in place", () {
    final dir = tempDir().path;
    final folder = ProjectFolder.resolve(fs, dir);
    expect(folder, isA<PlainFolder>());
    expect(folder!.writableDirs, [dir]);
  });

  test("is none where unset, or where this machine has no folder", () {
    final file = File(p.join(tempDir().path, "f"))..writeAsStringSync("");
    expect(ProjectFolder.resolve(fs, null), isNull);
    expect(ProjectFolder.resolve(fs, p.join(tempDir().path, "gone")), isNull);
    expect(ProjectFolder.resolve(fs, file.path), isNull);
  });
}
