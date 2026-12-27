import "dart:io";

import "package:file/local.dart";
import "package:file/memory.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;
import "package:entoli_core/model/sandbox_denials.dart";
import "package:entoli_core/model/shell.dart";

void main() {
  late String root;
  late String workspace;
  late String outside;
  late CommandSandbox sandbox;

  setUp(() {
    final dir = Directory.systemTemp.createTempSync("sandbox-denials-test");
    addTearDown(() => dir.deleteSync(recursive: true));
    root = dir.path;
    workspace = p.join(root, "ws");
    outside = p.join(root, "repo");
    Directory(workspace).createSync();
    Directory(outside).createSync();
    sandbox = CommandSandbox(
      workspace: workspace,
      tmp: p.join(root, "tmp"),
      home: "/home/u",
    );
  });

  List<String> denials(String output, {List<String> readOnly = const []}) =>
      sandboxDenials(
        const LocalFileSystem(),
        output,
        sandbox,
        cwd: outside,
        readOnly: readOnly,
      );

  test("reads the path each tool's error names", () {
    final file = p.join(outside, "f");
    // Seatbelt's EPERM and Landlock's EACCES, as BSD and GNU tools, the
    // shell, git, Python and Dart print them.
    for (final line in [
      "touch: $file: Operation not permitted",
      "touch: cannot touch '$file': Permission denied",
      "mkdir: cannot create directory ‘$file’: Permission denied",
      "/bin/sh: $file: Operation not permitted",
      "fatal: Unable to create '$file': Operation not permitted",
      "PermissionError: [Errno 1] Operation not permitted: '$file'",
      "FileSystemException: Cannot create file, path = '$file' "
          "(OS Error: Operation not permitted, errno = 1)",
    ]) {
      expect(denials(line), [file], reason: line);
    }
  });

  test("a relative path is read from where the command stood, ~ from the "
      "home", () {
    expect(denials("touch: lib/x: Operation not permitted"), [
      p.join(outside, "lib", "x"),
    ]);
    expect(denials("bash: ~/.zshrc: Permission denied"), ["/home/u/.zshrc"]);
  });

  test("a granted path, a read-only one and a program name are not "
      "denials", () {
    expect(denials("touch: $workspace/x: Operation not permitted"), isEmpty);
    expect(denials("cp: ${p.join(root, "tmp")}/x: Permission denied"), isEmpty);
    expect(
      denials(
        "touch: $outside/skill/x: Permission denied",
        readOnly: [p.join(outside, "skill")],
      ),
      isEmpty,
    );
    expect(
      denials("sandbox-exec: execvp() of 'ps' failed: Operation not permitted"),
      isEmpty,
    );
  });

  test("a failure that names no refused write is none", () {
    expect(denials(""), isEmpty);
    expect(
      denials("Some tests failed.\nerror: lib/x.dart:3: missing ;"),
      isEmpty,
    );
  });

  group("Windows", () {
    late MemoryFileSystem fs;
    late CommandSandbox win;

    setUp(() {
      fs = MemoryFileSystem(style: FileSystemStyle.windows);
      fs
          .directory(r"C:\Users\me\.config\entoli\ws")
          .createSync(recursive: true);
      fs.directory(r"C:\Users\me\work").createSync(recursive: true);
      win = CommandSandbox(
        workspace: r"C:\Users\me\.config\entoli\ws",
        tmp: r"C:\Users\me\.config\entoli\tmp",
        home: r"C:\Users\me",
      );
    });

    List<String> denied(String output, {List<String> readOnly = const []}) =>
        sandboxDenials(
          fs,
          output,
          win,
          cwd: r"C:\Users\me\work",
          readOnly: readOnly,
        );

    test("reads Access is denied and MSYS's Permission denied", () {
      expect(
        denied(r"touch: cannot touch 'C:\Users\me\work\f': Permission denied"),
        [r"C:\Users\me\work\f"],
      );
      expect(denied(r"touch: C:\Users\me\work\f: Access is denied"), [
        r"C:\Users\me\work\f",
      ]);
      expect(denied(r"copy: c:\Users\me\work\f: Access is denied"), [
        r"c:\Users\me\work\f",
      ]);
    });

    test(
      "a relative path is read from where the command stood, ~ from home",
      () {
        expect(denied(r"touch: sub\f: Access is denied"), [
          r"C:\Users\me\work\sub\f",
        ]);
        expect(denied(r"bash: ~\.zshrc: Permission denied"), [
          r"C:\Users\me\.zshrc",
        ]);
      },
    );

    test("Git Bash's /c/... paths become the drive paths they mean", () {
      expect(denied(r"touch: /c/Users/me/work/f: Permission denied"), [
        r"C:\Users\me\work\f",
      ]);
      expect(
        sandboxDenials(
          fs,
          r"touch: sub\f: Access is denied",
          win,
          cwd: r"/c/Users/me/work",
        ),
        [r"C:\Users\me\work\sub\f"],
      );
      expect(denied(r"bash: /dev/null: Permission denied"), isEmpty);
    });

    test(
      "a granted path compares case-insensitively, and devices are left out",
      () {
        expect(
          denied(r"touch: c:\users\me\.config\entoli\ws\x: Access is denied"),
          isEmpty,
        );
        expect(
          denied(
            r"touch: C:\Users\me\work\skill\x: Permission denied",
            readOnly: [r"C:\Users\me\work\skill"],
          ),
          isEmpty,
        );
        expect(denied(r"error: \\.\pipe\thing: Access is denied"), isEmpty);
      },
    );

    test("names at most five denials, ignoring repeats in case", () {
      final output = [
        for (var i = 0; i < 7; i++)
          "touch: C:\\Users\\me\\work\\f$i: Access is denied",
        r"touch: c:\users\me\work\f0: Access is denied",
      ].join("\n");
      expect(denied(output), hasLength(5));
    });
  });
}
