import "dart:ffi" show Abi;
import "dart:io";

import "package:entoli_app/data/local/startup_tools.dart";
import "package:entoli_core/model/shell.dart";
import "package:entoli_shell/entoli_shell.dart" show makeExecutable;
import "package:entoli_shell/ish_pipe.dart" show IshCliGuest;
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;

import "../../fakes.dart";
import "../../harness.dart";
import "../builtin/builtin_fakes.dart" show FakeShell;
import "../fake_network.dart";

void main() {
  late String temp;

  setUp(() => temp = tempConfig().dataDir);

  group("a desktop's", () {
    late String tools;
    late String machine;
    late List<String> ran;

    setUp(() {
      tools = p.join(temp, "tools");
      machine = p.join(temp, "machine");
      ran = [];
    });

    File program(String folder, String name) {
      final file = File(p.join(folder, name))..createSync(recursive: true);
      makeExecutable(file.path);
      return file;
    }

    /// Over a machine whose programs [works] says run or do not.
    HostStartupTools over(
      FakeNetwork network, {
      bool Function(String program)? works,
    }) => HostStartupTools(
      tools,
      path: machine,
      abi: Abi.linuxX64,
      client: () => network,
      run: (program, arguments, {environment}) async {
        ran.add([p.basename(program), ...arguments].join(" "));
        return ProcessResult(0, works?.call(program) ?? true ? 0 : 1, "", "");
      },
    );

    test("what the machine has is left alone, and never shadowed", () async {
      for (final name in ["gh", "uv", "python3"]) {
        program(machine, name);
      }
      // The app's copy, from before the user installed their own.
      final stale = program(p.join(tools, "bin"), "gh");
      final network = FakeNetwork(const {});

      await over(network).install();

      expect(network.asked, 0);
      expect(stale.existsSync(), isFalse);
    });

    test("a download that is not the one pinned is not installed", () async {
      final url = ghReleases[Abi.linuxX64]!.url;
      final network = FakeNetwork.inHalves({url.path: List.filled(64, 1)});

      await over(network).install();

      expect(network.asked, 1);
      expect(File(p.join(tools, "bin", "gh")).existsSync(), isFalse);
      expect(Directory(tools).listSync().map((e) => p.basename(e.path)), [
        "bin",
      ], reason: "nothing half-fetched stays");
    });

    test("Python is fetched by uv where the machine's does not run", () async {
      program(machine, "gh");
      program(machine, "uv");
      program(machine, "python3");

      await over(
        FakeNetwork(const {}),
        works: (program) => p.basename(program) != "python3",
      ).install();

      expect(ran.last, startsWith("uv python install"));
    });

    test("the machine's own `python` is never shadowed", () async {
      program(machine, "gh");
      program(machine, "uv");
      // Windows' python.org install: a python, and no python3.
      program(machine, "python");
      File(p.join(tools, "python3.version"))
        ..createSync(recursive: true)
        ..writeAsStringSync(HostStartupTools.pythonVersion);
      final own = p.join(tools, "bin");
      program(own, "python3");
      final shadowing = program(own, "python");

      await over(FakeNetwork(const {})).install();
      expect(shadowing.existsSync(), isFalse);
      expect(File(p.join(own, "python3")).existsSync(), isTrue);
    });

    test("the app's Python goes whole once the machine has one", () async {
      final own = p.join(tools, "bin");
      for (final name in ["gh", "uv", "python3"]) {
        program(machine, name);
      }
      for (final name in ["python3", "python", "python3.13"]) {
        program(own, name);
      }

      await over(FakeNetwork(const {})).install();

      expect(Directory(own).listSync(), isEmpty);
    });

    test("what an interrupted download left is swept", () async {
      for (final name in ["gh", "uv", "python3"]) {
        program(machine, name);
      }
      final left = program(p.join(tools, ".download-abc"), "part");

      await over(FakeNetwork(const {})).install();

      expect(left.parent.existsSync(), isFalse);
    });

    test("every machine the app runs on has a build of each", () {
      expect(ghReleases.keys, unorderedEquals(uvReleases.keys));
      for (final file in [...ghReleases.values, ...uvReleases.values]) {
        expect(file.checksum.hex, hasLength(64), reason: "${file.url}");
      }
    });
  });

  group("a phone's", () {
    late FakeShell shell;
    late ShellResult answer;
    String? linux;

    setUp(() {
      answer = const ShellResult(returnCode: 0, output: "");
      shell = FakeShell((_) => answer);
      linux = null;
    });

    GuestStartupTools over() => GuestStartupTools(
      shell: shell,
      guest: IshCliGuest(rootfsDir: () => linux, dataDir: temp),
      linuxDir: () => linux,
      workspace: temp,
      background: FakeBackgroundWork(),
    );

    test("are installed once for each Linux, and not without one", () async {
      final tools = over();
      await tools.install();
      expect(shell.ran, isEmpty);

      linux = (Directory(p.join(temp, "alpine"))..createSync()).path;
      await tools.install();
      await tools.install();
      expect(shell.ran, ["apk add --no-cache github-cli python3"]);
    });

    test("a Linux picked during an install gets them too", () async {
      final alpine = Directory(p.join(temp, "alpine"))..createSync();
      final other = Directory(p.join(temp, "other"))..createSync();
      linux = alpine.path;
      final tools = over();
      final first = tools.install();
      linux = other.path;
      await Future.wait([first, tools.install()]);

      for (final dir in [alpine, other]) {
        expect(
          File(p.join(dir.path, GuestStartupTools.marker)).existsSync(),
          isTrue,
        );
      }
    });

    test("a failed install is tried again", () async {
      linux = (Directory(p.join(temp, "alpine"))..createSync()).path;
      answer = const ShellResult(returnCode: 1, output: "offline");
      final tools = over();
      await tools.install();
      await tools.install();
      expect(shell.ran, hasLength(2));
    });
  });
}
