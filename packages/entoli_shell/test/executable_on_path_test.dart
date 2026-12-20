import "dart:io";

import "package:entoli_shell/executable_on_path.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;

import "temp_dir.dart";

void main() {
  test("a bare name is found in the first directory on PATH that has it", () {
    final root = tempDir("executable_on_path_");
    final first = Directory(p.join(root.path, "first"))..createSync();
    final second = Directory(p.join(root.path, "second"))..createSync();
    File(p.join(second.path, "bunx")).writeAsStringSync("");

    final found = ExecutableOnPath("bunx", {
      "PATH": "${first.path}:${second.path}",
    }, windows: false).locate();

    expect(found, p.join(second.path, "bunx"));
  });

  test("a bare name on no directory of PATH is not found", () {
    final root = tempDir("executable_on_path_");
    final found = ExecutableOnPath("bunx", {
      "PATH": root.path,
    }, windows: false).locate();
    expect(found, isNull);
  });

  test("a path is taken as it is, or not at all", () {
    final root = tempDir("executable_on_path_");
    final file = File(p.join(root.path, "tool"))..writeAsStringSync("");
    expect(
      ExecutableOnPath(file.path, const {}, windows: false).locate(),
      file.path,
    );
    expect(
      ExecutableOnPath(
        p.join(root.path, "missing"),
        const {},
        windows: false,
      ).locate(),
      isNull,
    );
  });

  test("Windows searches PATHEXT extensions and splits PATH at semicolons", () {
    final root = tempDir("executable_on_path_");
    final dir = Directory(p.join(root.path, "bin"))..createSync();
    File(p.join(dir.path, "bunx.exe")).writeAsStringSync("");

    final found = ExecutableOnPath("bunx", {
      "PATH": "C:\\Windows;${dir.path}",
      "PATHEXT": ".EXE;.CMD",
    }, windows: true).locate();

    expect(found, p.join(dir.path, "bunx.exe"));
  });
}
