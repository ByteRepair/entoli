import "dart:io";

import "package:file/local.dart";
import "package:file/memory.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;
import "package:entoli_shell/sandbox_grants.dart";
import "package:entoli_core/model/shell.dart" show commandDirs;

import "temp_dir.dart";

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory(tempDir("agent_chat_grants_").resolveSymbolicLinksSync());
  });

  group("toolchain caches", () {
    test("names the caches under home that exist, and only those", () {
      final home = p.join(tmp.path, "home");
      Directory(p.join(home, ".pub-cache")).createSync(recursive: true);
      Directory(p.join(home, ".gradle")).createSync(recursive: true);

      final dirs = findToolchainCaches(home: home, path: "");

      expect(dirs, [p.join(home, ".pub-cache"), p.join(home, ".gradle")]);
    });

    test("a cache moved by its variable is the one named", () {
      final pub = Directory(p.join(tmp.path, "pub"))..createSync();

      final dirs = findToolchainCaches(
        home: null,
        path: "",
        environment: {"PUB_CACHE": pub.path},
      );

      expect(dirs, [pub.path]);
    });

    test("Flutter's own bin/cache, through the link on PATH", () {
      // Homebrew's shape: `bin/flutter` on PATH links into the SDK, whose
      // `bin/cache` is where every run stamps its engine.
      final sdk = Directory(p.join(tmp.path, "sdk", "flutter", "bin"))
        ..createSync(recursive: true);
      File(p.join(sdk.path, "flutter")).writeAsStringSync("");
      Directory(p.join(sdk.path, "cache")).createSync();
      final onPath = Directory(p.join(tmp.path, "brew", "bin"))
        ..createSync(recursive: true);
      Link(
        p.join(onPath.path, "flutter"),
      ).createSync(p.join(sdk.path, "flutter"));

      final dirs = findToolchainCaches(home: null, path: onPath.path);

      expect(dirs, [p.join(sdk.path, "cache")]);
    }, skip: Platform.isWindows ? "a link on PATH is the POSIX shape" : null);
  });

  group("toolchain homes", () {
    test("names the version managers' folders that exist", () {
      final home = p.join(tmp.path, "home");
      Directory(
        p.join(home, ".local", "share", "uv"),
      ).createSync(recursive: true);
      Directory(p.join(home, ".rustup")).createSync(recursive: true);

      expect(findToolchainHomes(home: home), [
        p.join(home, ".local", "share", "uv"),
        p.join(home, ".rustup"),
      ]);
    });
  });

  group("a repository's git directory", () {
    late String workspace;
    late String repo;

    setUp(() {
      workspace = p.join(tmp.path, "workspace");
      repo = p.join(tmp.path, "repo");
      final gitdir = p.join(repo, ".git", "worktrees", "tree");
      Directory(gitdir).createSync(recursive: true);
      File(p.join(gitdir, "commondir")).writeAsStringSync("../..\n");
      final tree = Directory(p.join(workspace, "tree", "lib"))
        ..createSync(recursive: true);
      File(
        p.join(tree.parent.path, ".git"),
      ).writeAsStringSync("gitdir: $gitdir\n");
    });

    test("a worktree's is its repository's", () {
      expect(
        repositoryGitDirs(
          const LocalFileSystem(),
          [p.join(workspace, "tree", "lib")],
          [workspace],
        ),
        [p.join(repo, ".git")],
      );
    });

    test("a checkout outside the grant is granted its .git alone", () {
      expect(
        repositoryGitDirs(
          const LocalFileSystem(),
          [p.join(repo, "src")],
          [workspace],
        ),
        [p.join(repo, ".git")],
      );
    });

    test("a checkout inside the grant needs nothing more", () {
      final checkout = p.join(workspace, "plain");
      Directory(p.join(checkout, ".git")).createSync(recursive: true);
      expect(
        repositoryGitDirs(const LocalFileSystem(), [checkout], [workspace]),
        isEmpty,
      );
    });
  });

  group("where a command works", () {
    String resolve(String path) => path.replaceFirst("~", "/home/u");

    test("where it stands, each cd, and each git -C", () {
      expect(
        commandDirs(
          ["cd sub", "git -C ../other status", "git -C ~/repo log"],
          "/ws",
          resolve,
        ),
        ["/ws", "/ws/sub", "/ws/other", "/home/u/repo"],
      );
    });

    test("a segment that is not plain text names nothing", () {
      expect(commandDirs([r"cd $DIR"], "/ws", resolve), ["/ws"]);
    });
  });

  group("Windows paths", () {
    final windows = p.Context(style: p.Style.windows);

    test("caches under the profile and AppData", () {
      final fs = MemoryFileSystem(style: FileSystemStyle.windows);
      fs.directory(r"C:\Users\me\.cargo\registry").createSync(recursive: true);
      fs.directory(r"C:\Users\me\.nuget\packages").createSync(recursive: true);
      fs
          .directory(r"C:\Users\me\AppData\Local\Pub\Cache")
          .createSync(recursive: true);
      fs
          .directory(r"C:\Users\me\AppData\Local\npm-cache")
          .createSync(recursive: true);
      fs
          .directory(r"C:\Users\me\AppData\Roaming\npm-cache")
          .createSync(recursive: true);

      final dirs = findToolchainCaches(
        home: r"C:\Users\me",
        path: "",
        environment: const {
          "LOCALAPPDATA": r"C:\Users\me\AppData\Local",
          "APPDATA": r"C:\Users\me\AppData\Roaming",
        },
        fs: fs,
        paths: windows,
      );

      expect(dirs, [
        r"C:\Users\me\.cargo\registry",
        r"C:\Users\me\.nuget\packages",
        r"C:\Users\me\AppData\Local\Pub\Cache",
        r"C:\Users\me\AppData\Local\npm-cache",
        r"C:\Users\me\AppData\Roaming\npm-cache",
      ]);
    });

    test("uv's folders under AppData", () {
      final fs = MemoryFileSystem(style: FileSystemStyle.windows);
      fs.directory(r"C:\Users\me\AppData\Local\uv").createSync(recursive: true);
      fs
          .directory(r"C:\Users\me\AppData\Roaming\uv\data")
          .createSync(recursive: true);

      expect(
        findToolchainHomes(
          home: r"C:\Users\me",
          environment: const {
            "LOCALAPPDATA": r"C:\Users\me\AppData\Local",
            "APPDATA": r"C:\Users\me\AppData\Roaming",
          },
          fs: fs,
          paths: windows,
        ),
        [
          r"C:\Users\me\AppData\Local\uv",
          r"C:\Users\me\AppData\Roaming\uv\data",
        ],
      );
    });

    test("system temp folders from TEMP, TMP and SystemRoot", () {
      final fs = MemoryFileSystem(style: FileSystemStyle.windows);
      fs
          .directory(r"C:\Users\me\AppData\Local\Temp")
          .createSync(recursive: true);
      fs.directory(r"C:\Windows\Temp").createSync(recursive: true);

      expect(
        windowsSystemTemps(
          environment: const {
            "TEMP": r"C:\Users\me\AppData\Local\Temp",
            "TMP": r"C:\Users\me\AppData\Local\Temp",
            "SystemRoot": r"C:\Windows",
          },
          fs: fs,
          paths: windows,
        ),
        [r"C:\Users\me\AppData\Local\Temp", r"C:\Windows\Temp"],
      );
    });
  });
}
