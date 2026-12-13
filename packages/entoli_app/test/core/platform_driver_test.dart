import "dart:io";

import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;
import "package:entoli_core/model/config.dart";
import "package:entoli_app/core/platform/host.dart"
    show byteRepairBinDir, setupComplete;
import "package:entoli_core/model/builtin_project.dart";
import "package:entoli_core/model/models.dart" show CompletionKind;
import "package:entoli_core/model/rootfs.dart";
import "package:entoli_core/model/rootfs_store.dart";
import "package:entoli_shell/entoli_shell.dart"
    show
        HostCliGuest,
        HostTerminal,
        Proot,
        ProotTerminal,
        ShellDriver,
        TerminalSetup,
        Toolset;

import "../fakes.dart";
import "../harness.dart";

/// What a turn runs under on the machine itself, where the tools a built-in
/// project's setup fetched have to reach its commands and no one else's. The
/// driver is asked per command, so what is pinned here is the resolution,
/// not a shell process.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppConfig config;
  late AppConfig unmarked;

  setUp(() {
    config = tempConfig();
    unmarked = tempConfig();
  });

  const binDir = "/cache/entoli/byte-repair/bin";

  const proot = Proot(
    binary: "/data/app/pkg/lib/arm/libproot.so",
    loader: "/data/app/pkg/lib/arm/libproot-loader.so",
    tmpDir: "/cache/entoli/tools/tmp",
    resolvConf: "/cache/entoli/tools/etc/resolv.conf",
  );

  TerminalSetup setupOf({
    String? bin,
    String? loginPath,
    String? rootfsId,
    RootfsStore? store,
  }) => TerminalSetup(
    config: config,
    environment: () => const {},
    rootfsId: () => rootfsId,
    rootfsStore: store ?? FakeRootfsStore(),
    tools: const Toolset(environment: {}, proot: proot),
    abi: "x86_64",
    loginPath: loginPath,
    byteRepairBinDir: bin,
  );

  ShellDriver? driverOf({String? project, String? bin = binDir}) =>
      const HostTerminal().driverFor(setupOf(bin: bin), project: project);

  test("PATH injection happens for setup projects with a bin", () {
    final path = driverOf(project: "byte-repair")!.environment["PATH"];
    // Ahead of the machine's own directories, so a fetched tool shadows a
    // system one rather than the other way round.
    expect(path, startsWith("$binDir:"));

    // No other project's turns see the bin directory.
    expect(driverOf(project: null)?.environment["PATH"], isNull);
    expect(driverOf(project: "some-project")?.environment["PATH"], isNull);

    // And no bin directory, no injection.
    expect(
      driverOf(bin: null, project: "byte-repair")?.environment["PATH"],
      isNull,
    );
    expect(driverOf(bin: null, project: null)?.environment["PATH"], isNull);
  });

  test(
    "the bin directory goes ahead of the login PATH, not the inherited one",
    () {
      final driver = const HostTerminal().driverFor(
        setupOf(bin: binDir, loginPath: "/home/u/.local/bin:/usr/bin"),
        project: "byte-repair",
      );
      expect(
        driver!.environment["PATH"],
        "$binDir:/home/u/.local/bin:/usr/bin",
      );
    },
  );

  test("all proot projects run the same selected rootfs", () {
    final store = FakeRootfsStore(installed: {"alpine"});
    ShellDriver? forProject(String project) => const ProotTerminal().driverFor(
      setupOf(rootfsId: "alpine", store: store),
      project: project,
    );
    List<String> command(String project) =>
        forProject(project)!.commandFor("/workspace/chats/chat", "/workspace");

    String rootfs(String project) {
      final args = command(project);
      return args[args.indexOf("-r") + 1];
    }

    expect(rootfs("byte-repair"), "/rootfs/alpine");
    expect(rootfs("another-project"), "/rootfs/alpine");
  });

  test("the guest binds a project's skill directories only where they exist "
      "on disk", () {
    final project = ByteRepairProject().dir;
    final home = config.projectWorkspaceDir(project: project);
    final cwd = p.join(home, "chats", "abc-123");
    // The value of the argument after [flag], as in `proot_test.dart`.
    List<String> bindsOf(ShellDriver driver) {
      final command = driver.commandFor(cwd, home);
      return [
        for (var i = 0; i < command.length - 1; i++)
          if (command[i] == "-b") command[i + 1],
      ];
    }

    // Neither directory is written yet: byte-repair ships agents alone, and
    // a turn has not run to make the rest. proot refuses a binding to a
    // path that is not there, so the driver binds none of byte-repair's.
    ShellDriver? guest() => const ProotTerminal().driverFor(
      setupOf(
        rootfsId: "alpine",
        store: FakeRootfsStore(installed: {"alpine"}),
      ),
      project: project,
    );

    expect(
      guest()!.hostToGuestPaths.keys.any((k) => k.contains("byte-repair")),
      isFalse,
    );

    // The directories existing is the only difference: the setup or a first
    // turn made them, and the next command binds and maps them.
    Directory(
      config.bundledSkillsDir(project: project),
    ).createSync(recursive: true);
    Directory(
      config.promptsDir(CompletionKind.skill, project: project),
    ).createSync(recursive: true);

    final driver = guest()!;
    final mapped = driver.hostToGuestPaths;
    expect(
      mapped[config.bundledSkillsDir(project: project)],
      "/opt/skills-bundled-project",
    );
    expect(
      mapped[config.promptsDir(CompletionKind.skill, project: project)],
      "/opt/skills-project",
    );
    expect(
      bindsOf(driver).where((b) => b.contains("/skills")),
      containsAll([
        "${config.bundledSkillsDir(project: project)}:"
            "/opt/skills-bundled-project",
        "${config.promptsDir(CompletionKind.skill, project: project)}:"
            "/opt/skills-project",
      ]),
    );
  });

  test("setup reads as done only where the marker names a binary that is "
      "there, since the cache can be cleared between setups", () {
    // A desktop's: the machine's own shell runs commands with no Linux
    // picked.
    const linux = NoLinux();
    final project = ByteRepairProject().dir;
    final real = byteRepairBinDir(config.dataDir);
    // No marker: gated whatever else is true.
    expect(setupComplete(config, project, real, linux: linux), isFalse);
    // Marker without the binary: the gate stays up, honestly.
    File(config.setupCompleteFile(project: project))
      ..createSync(recursive: true)
      ..writeAsStringSync("done");
    expect(setupComplete(config, project, real, linux: linux), isFalse);
    // Both: through.
    Directory(real!).createSync(recursive: true);
    File(p.join(real, "esbmc")).writeAsStringSync("");
    expect(setupComplete(config, project, real, linux: linux), isTrue);
    // The binary alone is nothing without the marker.
    expect(setupComplete(unmarked, project, real, linux: linux), isFalse);
  });

  test("a guest env with no rootfs picked gates the marker alone too", () {
    // The env half of the same gate, at the seam it lives on: a phone with
    // no Linux picked has no shell to run a setup in, so a marker left from
    // an earlier one under a rootfs is not "done".
    final project = ByteRepairProject().dir;
    File(config.setupCompleteFile(project: project))
      ..createSync(recursive: true)
      ..writeAsStringSync("done");
    expect(
      setupComplete(
        config,
        project,
        null,
        linux: const ProotLinux("arm64-v8a"),
      ),
      isFalse,
    );
  });

  test("an Android build with no proot in it says so, and runs nothing", () {
    final terminal = const ProotTerminal().open(
      TerminalSetup(
        config: config,
        environment: () => const {},
        rootfsId: () => "alpine",
        rootfsStore: FakeRootfsStore(installed: {"alpine"}),
        abi: "arm64-v8a",
      ),
    );
    expect(terminal.linux, isA<MissingProotLinux>());
    expect(terminal.shell.canRunCommands, isFalse);
    expect(terminal.cliGuest, isNull);
  });

  test("a desktop runs commands and CLIs in the machine's own shell", () {
    final terminal = const HostTerminal().open(setupOf());
    expect(terminal.linux, isA<NoLinux>());
    expect(terminal.cliGuest, isA<HostCliGuest>());
  });

  test("a desktop runs commands with or without a Linux picked; a phone "
      "only with one it offers", () {
    expect(const NoLinux().runsCommandsWith(null), isTrue);
    expect(const NoLinux().runsCommandsWith("alpine"), isTrue);
    const phone = ProotLinux("arm64-v8a");
    expect(phone.runsCommandsWith(null), isFalse);
    // Picked on iOS, which this phone does not run.
    expect(phone.runsCommandsWith("alpine-arm64"), isFalse);
    expect(phone.runsCommandsWith("alpine"), isTrue);
  });
}
