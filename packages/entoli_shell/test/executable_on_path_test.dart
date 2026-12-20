import "dart:io";

import "package:entoli_shell/executable_on_path.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;

import "temp_dir.dart";

String get _separator => Platform.isWindows ? ";" : ":";

void _makeExecutable(File file) {
  if (Platform.isWindows) return;
  final result = Process.runSync("chmod", ["+x", file.path]);
  if (result.exitCode != 0) {
    throw StateError("chmod failed for ${file.path}: ${result.stderr}");
  }
}

void main() {
  test("a bare name is found in the first directory on PATH that has it", () {
    final root = tempDir("executable_on_path_");
    final first = Directory(p.join(root.path, "first"))..createSync();
    final second = Directory(p.join(root.path, "second"))..createSync();
    final bunx = File(p.join(second.path, "bunx"))..writeAsStringSync("");
    _makeExecutable(bunx);

    final found = ExecutableOnPath("bunx", {
      "PATH": [first.path, second.path].join(_separator),
    }, windows: Platform.isWindows).locate();

    expect(found, p.join(second.path, "bunx"));
  });

  test("a bare name on no directory of PATH is not found", () {
    final root = tempDir("executable_on_path_");
    final found = ExecutableOnPath("bunx", {
      "PATH": root.path,
    }, windows: Platform.isWindows).locate();
    expect(found, isNull);
  });

  test("a path is taken as it is, or not at all", () {
    final root = tempDir("executable_on_path_");
    final file = File(p.join(root.path, "tool"))..writeAsStringSync("");
    _makeExecutable(file);
    expect(
      ExecutableOnPath(
        file.path,
        const {},
        windows: Platform.isWindows,
      ).locate(),
      file.path,
    );
    expect(
      ExecutableOnPath(
        p.join(root.path, "missing"),
        const {},
        windows: Platform.isWindows,
      ).locate(),
      isNull,
    );
  });

  test("a relative PATH entry is resolved against the start directory", () {
    final root = tempDir("executable_on_path_");
    final bin = Directory(p.join(root.path, "bin"))..createSync();
    final tool = File(p.join(bin.path, "tool"))..writeAsStringSync("");
    _makeExecutable(tool);

    final found = ExecutableOnPath(
      "tool",
      {"PATH": p.join("bin")},
      windows: Platform.isWindows,
      directory: root.path,
    ).locate();

    expect(found, p.join(bin.path, "tool"));
  });

  test("a relative path command is resolved against the start directory", () {
    final root = tempDir("executable_on_path_");
    final tool = File(p.join(root.path, "tool"))..writeAsStringSync("");
    _makeExecutable(tool);

    final found = ExecutableOnPath(
      "./tool",
      const {},
      windows: Platform.isWindows,
      directory: root.path,
    ).locate();

    expect(found, p.join(root.path, "tool"));
  }, skip: Platform.isWindows);

  test("a non-executable file does not shadow a later executable", () {
    final root = tempDir("executable_on_path_");
    final first = Directory(p.join(root.path, "first"))..createSync();
    final second = Directory(p.join(root.path, "second"))..createSync();
    File(p.join(first.path, "bunx")).writeAsStringSync("");
    final bunx = File(p.join(second.path, "bunx"))..writeAsStringSync("");
    _makeExecutable(bunx);

    final found = ExecutableOnPath("bunx", {
      "PATH": [first.path, second.path].join(_separator),
    }, windows: Platform.isWindows).locate();

    expect(found, p.join(second.path, "bunx"));
  }, skip: Platform.isWindows);

  test("an empty PATH entry is the start directory", () {
    final root = tempDir("executable_on_path_");
    final tool = File(p.join(root.path, "tool"))..writeAsStringSync("");
    _makeExecutable(tool);

    final found = ExecutableOnPath(
      "tool",
      const {"PATH": ""},
      windows: false,
      directory: root.path,
    ).locate();

    expect(found, p.join(root.path, "tool"));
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
