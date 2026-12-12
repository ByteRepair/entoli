import "dart:io";

import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;

import "workspace_packages.dart";

Map<String, String> _rows(File csv) => {
  for (final row in RegExp(
    r'^([a-z]\w*(?:\.\w+)+),(.*)',
    multiLine: true,
  ).allMatches(csv.readAsStringSync()))
    row[1]!: row[2]!,
};

void main() {
  final dirs = [
    for (final package in packageDirs)
      if (Directory(p.join(package.path, "l10n")) case final dir
          when dir.existsSync())
        dir,
  ];

  test("finds the packages' l10n directories", () {
    expect(dirs, isNotEmpty);
  });

  for (final dir in dirs) {
    test(
      "${dir.path} has a row only for what English says, and none empty",
      () {
        final said = _rows(File(p.join(dir.path, "en.csv"))).keys.toSet();
        for (final file in dir.listSync().whereType<File>()) {
          final rows = _rows(file);
          expect(rows.keys.toSet().difference(said), isEmpty);
          expect(
            rows.values.where((words) => words.isEmpty || words == '""'),
            isEmpty,
          );
        }
      },
    );
  }
}
