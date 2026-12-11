import "dart:convert";
import "dart:io";

import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/file_handoff.dart";
import "package:entoli_core/model/file_tools.dart"
    show outsideWorkspaces, resolveWorkspacePath;
import "package:entoli_core/model/shell.dart" show cdTarget, commandPath;
import "package:entoli_core/model/workspace.dart";
import "package:path/path.dart" as p;

import "../fakes.dart";
import "../harness.dart";

void main() {
  late AppConfig config;
  late String dir;

  setUp(() {
    config = tempConfig();
    dir = config.projectWorkspaceDir();
  });

  group("listing", () {
    test("folders come before files, each by name", () async {
      Directory("$dir/zeta").createSync();
      Directory("$dir/alpha").createSync();
      File("$dir/b.txt").writeAsStringSync("b");
      File("$dir/a.txt").writeAsStringSync("a");

      final entries = await const LocalWorkspace(LocalFileSystem()).list(dir);

      expect(entries.map((e) => e.name), ["alpha", "zeta", "a.txt", "b.txt"]);
      expect(entries.map((e) => e.isDirectory), [true, true, false, false]);
    });

    test("names are sorted without regard to case", () async {
      for (final name in ["Beta.txt", "alpha.txt", "Charlie.txt"]) {
        File("$dir/$name").writeAsStringSync("x");
      }

      final entries = await const LocalWorkspace(LocalFileSystem()).list(dir);

      expect(entries.map((e) => e.name), [
        "alpha.txt",
        "Beta.txt",
        "Charlie.txt",
      ]);
    });

    test("a file carries its size and a folder does not", () async {
      File("$dir/a.txt").writeAsStringSync("hello");
      Directory("$dir/sub").createSync();

      final entries = await const LocalWorkspace(LocalFileSystem()).list(dir);

      expect(entries.singleWhere((e) => e.name == "a.txt").size, 5);
      expect(entries.singleWhere((e) => e.name == "sub").size, 0);
    });

    // A workspace is created with the chat and may never be written to, so a
    // missing one is empty rather than a page that fails to draw.
    test("a folder that is not there is empty", () async {
      expect(
        await const LocalWorkspace(LocalFileSystem()).list("$dir/never-made"),
        isEmpty,
      );
    });
  });

  group("what the viewer will try", () {
    test("a known extension, whatever its case", () {
      expect(looksTextual("notes.md"), isTrue);
      expect(looksTextual("README.MD"), isTrue);
      expect(looksTextual("main.dart"), isTrue);
    });

    test("anything else is another app's", () {
      expect(looksTextual("photo.png"), isFalse);
      expect(looksTextual("clip.mp4"), isFalse);
      expect(looksTextual("archive.zip"), isFalse);
    });

    // What the agent writes without one: README, Makefile, every dotfile.
    test("a name with no extension", () {
      expect(looksTextual("Makefile"), isTrue);
      expect(looksTextual(".gitignore"), isTrue);
    });
  });

  group("reading a text file", () {
    test("a small one comes back whole", () async {
      File("$dir/a.txt").writeAsStringSync("hello\nthere");

      final content = await const LocalWorkspace(
        LocalFileSystem(),
      ).readTextHead("$dir/a.txt");

      expect(content!.text, "hello\nthere");
      expect(content.truncated, isFalse);
    });

    test("a big one stops at the cap and says so", () async {
      File("$dir/big.log").writeAsStringSync("x" * (textViewLimit + 500));

      final content = await const LocalWorkspace(
        LocalFileSystem(),
      ).readTextHead("$dir/big.log");

      expect(content!.text.length, textViewLimit);
      expect(content.truncated, isTrue);
    });

    // The cap falls on a byte, so the last character can be half of one.
    test("a character the cap cut in half is dropped, not decoded", () async {
      File("$dir/big.log").writeAsBytesSync([
        ...utf8.encode("x" * (textViewLimit - 1)),
        ...utf8.encode("é" * 10),
      ]);

      final content = await const LocalWorkspace(
        LocalFileSystem(),
      ).readTextHead("$dir/big.log");

      expect(content!.text.length, textViewLimit - 1);
      expect(content.truncated, isTrue);
    });

    test("nor is one that is not UTF-8", () async {
      File("$dir/a.txt").writeAsBytesSync([0x68, 0xc3, 0x28, 0x69]);

      expect(
        await const LocalWorkspace(
          LocalFileSystem(),
        ).readTextHead("$dir/a.txt"),
        isNull,
      );
    });

    test("an empty file is text with nothing in it", () async {
      File("$dir/a.txt").writeAsStringSync("");

      expect(
        (await const LocalWorkspace(
          LocalFileSystem(),
        ).readTextHead("$dir/a.txt"))!.text,
        isEmpty,
      );
    });

    // The listing under the explorer is re-read, and the agent writes to the
    // same folder, so a tapped file can be gone by the time this runs.
    test(
      "one that is no longer there is an error rather than an empty page",
      () {
        expect(
          const LocalWorkspace(LocalFileSystem()).readTextHead("$dir/gone.txt"),
          throwsException,
        );
      },
    );
  });

  group("writing what arrived", () {
    test("a path creates the folders it names", () async {
      await const LocalWorkspace(
        LocalFileSystem(),
      ).writeIncoming(dir, [incomingFile("notes/today/a.txt", "one")]);

      expect(File("$dir/notes/today/a.txt").readAsStringSync(), "one");
    });

    test("several files land together", () async {
      await const LocalWorkspace(LocalFileSystem()).writeIncoming(dir, [
        incomingFile("a.txt", "a"),
        incomingFile("b.txt", "b"),
      ]);

      expect(File("$dir/a.txt").readAsStringSync(), "a");
      expect(File("$dir/b.txt").readAsStringSync(), "b");
    });

    // The name was written by whatever app shared the file, which is why it is
    // sanitised on the way in rather than trusted.
    test("a path climbing out of the workspace is written inside it", () async {
      await const LocalWorkspace(
        LocalFileSystem(),
      ).writeIncoming(dir, [incomingFile("../../settings.json", "stolen")]);

      expect(File("$dir/settings.json").readAsStringSync(), "stolen");
      expect(
        File(p.join(dir, "..", "..", "settings.json")).existsSync(),
        isFalse,
      );
    });

    test("an absolute path is written inside it too", () async {
      await const LocalWorkspace(
        LocalFileSystem(),
      ).writeIncoming(dir, [incomingFile("/etc/passwd", "nope")]);

      expect(File("$dir/etc/passwd").readAsStringSync(), "nope");
    });
  });

  /// What the platform staged is moved, not read: a share of twenty photos
  /// would otherwise be twenty photos of heap for as long as the user takes to
  /// pick a workspace.
  group("what the platform staged", () {
    late String staging;

    setUp(() {
      staging = "${config.dataDir}/staged";
      Directory(staging).createSync(recursive: true);
    });

    /// Staged flat and named by its basename, the way Android's cache holds
    /// one, then offered under the workspace path it asked for.
    IncomingStaged staged(String path, [String text = "hi"]) {
      final file = File("$staging/${p.basename(path)}")
        ..writeAsStringSync(text);
      return IncomingStaged(path, file.path);
    }

    test("is moved, not copied", () async {
      final file = staged("shared.txt", "from elsewhere");
      await const LocalWorkspace(LocalFileSystem()).writeIncoming(dir, [file]);

      expect(File("$dir/shared.txt").readAsStringSync(), "from elsewhere");
      expect(File(file.staged).existsSync(), isFalse);
    });

    // The folder has to exist before a rename can land in it, which a write
    // would have created on its own.
    test("keeps the folder its name asks for", () async {
      await const LocalWorkspace(
        LocalFileSystem(),
      ).writeIncoming(dir, [staged("notes/a.txt", "deep")]);

      expect(File("$dir/notes/a.txt").readAsStringSync(), "deep");
    });

    // A missing source is the one failure the move's fallback to a copy must
    // not swallow. Pinned because a copy failing the same way would bury the
    // real cause and look like nothing.
    test("a staged copy that is no longer there is reported, not skipped", () {
      expect(
        const LocalWorkspace(
          LocalFileSystem(),
        ).writeIncoming(dir, [IncomingStaged("gone.txt", "$staging/gone.txt")]),
        throwsA(isA<FileSystemException>()),
      );
    });
  });

  group("making a folder", () {
    test("one that is already there is left alone", () async {
      File("$dir/notes/a.txt")
        ..createSync(recursive: true)
        ..writeAsStringSync("a");

      await const LocalWorkspace(LocalFileSystem()).createFolder(dir, "notes");

      expect(File("$dir/notes/a.txt").readAsStringSync(), "a");
    });
  });

  group("making a file", () {
    test("one whose name is taken is refused, its contents kept", () async {
      File("$dir/notes.md").writeAsStringSync("kept");

      await expectLater(
        const LocalWorkspace(LocalFileSystem()).createFile(dir, "notes.md"),
        throwsA(isA<FileSystemException>()),
      );
      expect(File("$dir/notes.md").readAsStringSync(), "kept");
    });
  });

  group("deleting", () {
    // The page's own deleting tests drive the same `deleteEntries` over the
    // real disk: a file gone with its neighbours standing, a folder gone
    // with everything in it. What is pinnaed here is the already-gone arm.

    // The listing under a selection is re-read, and the agent writes to the
    // same folder — so a path can be gone by the time this runs.
    test("one that is already gone is a deletion that happened", () async {
      File("$dir/a.txt").writeAsStringSync("a");

      await const LocalWorkspace(
        LocalFileSystem(),
      ).deleteEntries(["$dir/never-was", "$dir/a.txt"]);

      expect(File("$dir/a.txt").existsSync(), isFalse);
    });
  });

  group("safeRelativePath", () {
    test("keeps a folder", () {
      expect(safeRelativePath("notes/today/a.txt"), "notes/today/a.txt");
    });

    test("drops the segments that would climb", () {
      expect(safeRelativePath("../a/../../b.txt"), "a/b.txt");
    });

    test("a path with nothing left in it is still a name", () {
      expect(safeRelativePath("../.."), "file");
    });

    test("takes the separator a Windows share would use", () {
      expect(safeRelativePath(r"notes\today\a.txt"), "notes/today/a.txt");
    });
  });

  group("resolveWorkspacePath", () {
    const workspace = "chats/c1";
    String resolve(String path, {String? homePath}) =>
        resolveWorkspacePath(path, "$dir/$workspace", dir, homePath: homePath);
    bool outside(String path, {String? homePath}) => outsideWorkspaces(
      resolve(path, homePath: homePath),
      "$dir/$workspace",
      dir,
    );

    test(
      "a relative path lands in the chat's workspace, and is not outside",
      () {
        expect(resolve("notes/a.txt"), "$dir/$workspace/notes/a.txt");
        expect(outside("notes/a.txt"), isFalse);
      },
    );

    test("a chat-relative path lands in the chat's own, explicitly", () {
      expect(resolve("chat:notes/a.txt"), "$dir/$workspace/notes/a.txt");
      expect(outside("chat:notes/a.txt"), isFalse);
    });

    // A path copied out of a command into a file tool lands where the command
    // meant, not in a directory named after the variable.
    test("a workspace variable is read as the prefix it stands for", () {
      expect(
        resolve(r"$ENTOLI_PROJECT_WORKSPACE/notes/a.txt"),
        "$dir/notes/a.txt",
      );
      expect(
        resolve(r"${ENTOLI_PROJECT_WORKSPACE}/notes/a.txt"),
        "$dir/notes/a.txt",
      );
      expect(
        resolve(r"$ENTOLI_CHAT_WORKSPACE/notes/a.txt"),
        "$dir/$workspace/notes/a.txt",
      );
      expect(resolve(r"$ENTOLI_CHAT_WORKSPACE"), "$dir/$workspace");
      expect(outside(r"$ENTOLI_PROJECT_WORKSPACE/notes/a.txt"), isFalse);
    });

    test("and sanitised like one, so it cannot climb out", () {
      expect(
        resolve(r"$ENTOLI_PROJECT_WORKSPACE/../../etc/passwd"),
        "$dir/etc/passwd",
      );
    });

    // A `cd` or `make -C` into a variable names the workspace, so the
    // sandbox's directories and a grant name it too.
    test("a command's variable-led path goes through the same resolver", () {
      expect(
        commandPath(
          r"$ENTOLI_PROJECT_WORKSPACE/ini",
          "$dir/$workspace",
          resolve,
        ),
        "$dir/ini",
      );
      expect(
        cdTarget(["cd", r"$ENTOLI_CHAT_WORKSPACE"], "/elsewhere", resolve),
        "$dir/$workspace",
      );
    });

    test("a longer name that only starts the same is not the variable", () {
      expect(
        resolve(r"$ENTOLI_PROJECT_WORKSPACE_OLD/a.txt"),
        "$dir/$workspace/\$ENTOLI_PROJECT_WORKSPACE_OLD/a.txt",
      );
    });

    test("`~` follows the home it is given, the way the shell's would", () {
      expect(
        resolve("~/notes/a.txt", homePath: "$dir/$workspace"),
        "$dir/$workspace/notes/a.txt",
      );
      expect(resolve("~", homePath: "$dir/$workspace"), "$dir/$workspace");
      expect(outside("~/notes/a.txt", homePath: "$dir/$workspace"), isFalse);
    });

    test("and on a machine it is the user's home: past the workspaces", () {
      expect(
        resolve("~/notes/a.txt", homePath: "/home/yiannis"),
        "/home/yiannis/notes/a.txt",
      );
      expect(outside("~/notes/a.txt", homePath: "/home/yiannis"), isTrue);
    });

    test("without a home named, `~` falls back to the project workspace", () {
      expect(resolve("~/notes/a.txt"), "$dir/notes/a.txt");
    });

    test("as is one into the project's own", () {
      expect(outside("$dir/notes/a.txt"), isFalse);
    });

    test(
      "an absolute path the workspaces do not hold is the machine itself",
      () {
        expect(resolve("/etc/hosts"), "/etc/hosts");
        expect(outside("/etc/hosts"), isTrue);
      },
    );

    test("an absolute path that climbs is normalised before it is judged", () {
      expect(
        resolve("$dir/$workspace/notes/../../shared"),
        "$dir/chats/shared",
      );
      expect(outside("$dir/$workspace/notes/../../shared"), isFalse);
    });
  });
}
