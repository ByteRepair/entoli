import "dart:io";

import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/migrations.dart";
import "package:entoli_shell/entoli_shell.dart" show deleteTree;
import "package:entoli_shell/file_modes.dart" show setTreeWritable;
import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;

import "../harness.dart";

/// Byte Repair was a built-in project: what it leaves is an ordinary one, or
/// nothing where it was never used.
void main() {
  late AppConfig config;
  late String project;

  setUp(() {
    config = tempConfig();
    project = p.join(config.dataDir, "projects", "byte-repair");
  });

  File file(String path) => File(p.join(project, path))
    ..createSync(recursive: true)
    ..writeAsStringSync("x");

  /// As every launch left them: read-only.
  Future<void> bundledCopies() async {
    file("skills-bundled/byte-repair-spec/SKILL.md");
    await setTreeWritable(
      [p.join(project, "skills-bundled")],
      writable: false,
      executable: true,
    );
  }

  Future<void> retire() => runMigrations(
    const LocalFileSystem(),
    config.dataDir,
    fresh: false,
    deleteTree: deleteTree,
  );

  test(
    "its chats and workspace stay, in a project the user can delete",
    () async {
      await bundledCopies();
      final kept = [
        file("chats/one/conv.jsonl"),
        file("workspace/parser/src/parse.c"),
      ];
      final marker = file(".setup-complete");

      await retire();

      expect(kept.every((f) => f.existsSync()), isTrue);
      expect(marker.existsSync(), isFalse);
      expect(
        Directory(p.join(project, "skills-bundled")).existsSync(),
        isFalse,
      );
      expect(await config.projectNames(), contains("byte-repair"));
    },
  );

  test("one never used goes whole", () async {
    await bundledCopies();
    Directory(p.join(project, "workspace")).createSync();

    await retire();

    expect(Directory(project).existsSync(), isFalse);
  });

  test("a project the user made by that name since is theirs", () async {
    await retire();
    Directory(p.join(project, "workspace")).createSync(recursive: true);

    await retire();

    expect(Directory(project).existsSync(), isTrue);
  });

  test("the tools its setup installed go from the cache", () async {
    final cache = p.join(config.dataDir, "cache");
    File(
      p.join(cache, "byte-repair", "bin", "esbmc"),
    ).createSync(recursive: true);

    await deleteLeftovers(
      const LocalFileSystem(),
      dataDir: config.dataDir,
      cacheDir: cache,
      deleteTree: deleteTree,
    );

    expect(Directory(p.join(cache, "byte-repair")).existsSync(), isFalse);
  });
}
