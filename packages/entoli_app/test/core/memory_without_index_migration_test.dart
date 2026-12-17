import "dart:io";

import "package:entoli_core/model/migrations.dart";
import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;

import "../harness.dart";

/// memory-without-index: the search index goes, the memories stay.
void main() {
  test("each project's index is deleted, and nothing beside it", () async {
    final dataDir = tempConfig().dataDir;
    File(migrationStamp(dataDir)).writeAsStringSync("automatic-models");
    File at(String project, String name) =>
        File(p.join(dataDir, "projects", project, "memory", name));
    for (final project in ["default", "work"]) {
      at(project, "index.json")
        ..createSync(recursive: true)
        ..writeAsStringSync("{}");
      at(project, "memories.jsonl").writeAsStringSync("{}\n");
    }

    await runMigrations(const LocalFileSystem(), dataDir, fresh: false);

    for (final project in ["default", "work"]) {
      expect(at(project, "index.json").existsSync(), isFalse);
      expect(at(project, "memories.jsonl").existsSync(), isTrue);
    }
  });
}
