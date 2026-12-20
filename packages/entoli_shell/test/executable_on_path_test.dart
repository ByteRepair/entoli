import "dart:io";

import "package:entoli_shell/executable_on_path.dart";
import "package:entoli_shell/file_modes.dart" show makeExecutable;
import "package:entoli_shell/local_shell.dart" show LocalShell;
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;

import "temp_dir.dart";

/// A program at [path], in folders made for it.
String _program(String path) {
  File(path).createSync(recursive: true);
  makeExecutable(path);
  return path;
}

void main() {
  test("a bare name is found in the first directory on PATH that has it", () {
    final root = tempDir("executable_on_path_");
    final first = Directory(p.join(root.path, "first"))..createSync();
    final second = Directory(p.join(root.path, "second"))..createSync();
    final bunx = _program(p.join(second.path, "bunx"));

    final found = ExecutableOnPath("bunx", {
      "PATH": [first.path, second.path].join(LocalShell.listSeparator()),
    }).locate();

    expect(found, bunx);
  });

  test("a bare name on no directory of PATH is not found", () {
    final root = tempDir("executable_on_path_");
    final found = ExecutableOnPath("bunx", {"PATH": root.path}).locate();
    expect(found, isNull);
  });

  test("a path is taken as it is, or not at all", () {
    final root = tempDir("executable_on_path_");
    final file = _program(p.join(root.path, "tool"));
    expect(ExecutableOnPath(file, const {}).locate(), file);
    expect(
      ExecutableOnPath(p.join(root.path, "missing"), const {}).locate(),
      isNull,
    );
  });

  test("a relative PATH entry is resolved against the start directory", () {
    final root = tempDir("executable_on_path_");
    final bin = Directory(p.join(root.path, "bin"))..createSync();
    final tool = _program(p.join(bin.path, "tool"));

    final found = ExecutableOnPath("tool", {
      "PATH": "bin",
    }, directory: root.path).locate();

    expect(found, tool);
  });

  test("a relative path command is resolved against the start directory", () {
    final root = tempDir("executable_on_path_");
    final tool = _program(p.join(root.path, "tool"));

    final found = ExecutableOnPath(
      "./tool",
      const {},
      directory: root.path,
    ).locate();

    expect(found, tool);
  }, skip: Platform.isWindows);

  test("a non-executable file does not shadow a later executable", () {
    final root = tempDir("executable_on_path_");
    final first = Directory(p.join(root.path, "first"))..createSync();
    final second = Directory(p.join(root.path, "second"))..createSync();
    File(p.join(first.path, "bunx")).writeAsStringSync("");
    final bunx = _program(p.join(second.path, "bunx"));

    final found = ExecutableOnPath("bunx", {
      "PATH": [first.path, second.path].join(LocalShell.listSeparator()),
    }).locate();

    expect(found, bunx);
  }, skip: Platform.isWindows);

  test("an empty PATH entry is the start directory", () {
    final root = tempDir("executable_on_path_");
    final tool = _program(p.join(root.path, "tool"));

    final found = ExecutableOnPath(
      "tool",
      const {"PATH": ""},
      windows: false,
      directory: root.path,
    ).locate();

    expect(found, tool);
  }, skip: Platform.isWindows);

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

  test("Windows prefers a PATHEXT extension over an extensionless file", () {
    final root = tempDir("executable_on_path_");
    final dir = Directory(p.join(root.path, "bin"))..createSync();
    File(p.join(dir.path, "bunx")).writeAsStringSync("");
    File(p.join(dir.path, "bunx.cmd")).writeAsStringSync("");

    final found = ExecutableOnPath("bunx", {
      "PATH": dir.path,
      "PATHEXT": ".EXE;.CMD",
    }, windows: true).locate();

    expect(found, p.join(dir.path, "bunx.cmd"));
  });
}
