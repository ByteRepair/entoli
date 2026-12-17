import "dart:io";

import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;
import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/models.dart" show CompletionKind;
import "package:entoli_core/model/rootfs.dart";
import "package:entoli_shell/entoli_shell.dart"
    show
        EmulatedTerminal,
        HostCliGuest,
        HostTerminal,
        Proot,
        ProotTerminal,
        ShellDriver,
        TerminalSetup,
        Toolset;

import "package:entoli_shell/ish_pipe.dart" show IshCliGuest;
import "package:entoli_shell/proot.dart" show ProotCliGuest;

import "../fakes.dart";
import "../harness.dart";

/// What a turn runs under on the machine itself, where the
/// app's own tools have to reach its commands. The
/// driver is asked per command, so what is pinned here is the resolution,
/// not a shell process.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppConfig config;

  setUp(() {
    config = tempConfig();
  });

  const toolsDir = "/cache/entoli/tools";

  const proot = Proot(
    binary: "/data/app/pkg/lib/arm/libproot.so",
    loader: "/data/app/pkg/lib/arm/libproot-loader.so",
    tmpDir: "/cache/entoli/tools/tmp",
    resolvConf: "/cache/entoli/tools/etc/resolv.conf",
  );

  /// Alpine picked and installed by default, which the host's terminal
  /// ignores.
  TerminalSetup setupOf({
    String? hostTools,
    String? loginPath,
    Proot? withProot = proot,
    String? abi = "x86_64",
    String? rootfsId = "alpine",
    Set<String> installed = const {"alpine"},
  }) => TerminalSetup(
    config: config,
    environment: () => const {},
    rootfsId: () => rootfsId,
    rootfsStore: FakeRootfsStore(installed: installed),
    tools: Toolset(environment: const {}, proot: withProot),
    abi: abi,
    loginPath: loginPath,
    toolsDir: hostTools,
  );

  ShellDriver? driverOf({
    String? project,
    String? tools = toolsDir,
    String? loginPath,
  }) => const HostTerminal().driverFor(
    setupOf(hostTools: tools, loginPath: loginPath),
    project: project,
  );

  test("every project's commands find the app's tools, ahead of the "
      "machine's own", () {
    for (final project in [null, "some-project"]) {
      final environment = driverOf(project: project)!.environment;
      expect(environment["PATH"], startsWith("$toolsDir/bin:"));
      expect(environment["ENTOLI_TOOLS_DIR"], toolsDir);
    }
    expect(driverOf(tools: null)!.environment["PATH"], isNull);
  });

  test(
    "the bin directory goes ahead of the login PATH, not the inherited one",
    () {
      final driver = driverOf(loginPath: "/home/u/.local/bin:/usr/bin");
      expect(
        driver!.environment["PATH"],
        "$toolsDir/bin:/home/u/.local/bin:/usr/bin",
      );
    },
  );

  test("all proot projects run the same selected rootfs", () {
    ShellDriver? forProject(String project) =>
        const ProotTerminal().driverFor(setupOf(), project: project);
    List<String> command(String project) =>
        forProject(project)!.commandFor("/workspace/chats/chat", "/workspace");

    String rootfs(String project) {
      final args = command(project);
      return args[args.indexOf("-r") + 1];
    }

    expect(rootfs("work"), "/rootfs/alpine");
    expect(rootfs("another-project"), "/rootfs/alpine");
  });

  test("the guest binds a project's skill directories only where they exist "
      "on disk", () {
    final project = "work";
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

    // Neither directory is written yet: a turn
    // has not run to make them. proot refuses a binding to a path that is
    // not there, so the driver binds none of the project's.
    ShellDriver? guest() =>
        const ProotTerminal().driverFor(setupOf(), project: project);

    expect(
      guest()!.hostToGuestPaths.keys.any((k) => k.contains("projects/work/")),
      isFalse,
    );

    // The directories existing is the only difference: a first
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

  test("an Android build with no proot in it says so, and runs nothing", () {
    final terminal = const ProotTerminal().open(setupOf(withProot: null));
    expect(terminal.linux, isA<MissingProotLinux>());
    expect(terminal.shell.canRunCommands, isFalse);
    expect(terminal.cliGuest, isNull);
  });

  test(
    "an Android build that cannot read its ABI says so, and runs nothing",
    () {
      final terminal = const ProotTerminal().open(setupOf(abi: null));
      expect(
        terminal.linux,
        isA<MissingProotLinux>().having((l) => l.abi, "abi", isNull),
      );
      expect(terminal.shell.canRunCommands, isFalse);
      expect(terminal.cliGuest, isNull);
    },
  );

  test("an Android build with proot runs the picked Linux, CLIs included", () {
    final terminal = const ProotTerminal().open(setupOf());
    expect(terminal.linux, isA<ProotLinux>());
    expect(terminal.shell.canRunCommands, isTrue);
    expect(terminal.cliGuest, isA<ProotCliGuest>());
  });

  test("proot drives nothing for a Linux not installed, or one this device "
      "does not offer", () {
    expect(
      const ProotTerminal().driverFor(setupOf(installed: const {})),
      isNull,
    );
    // iOS's Alpine, as a backup restored from an iPhone would pick.
    expect(
      const ProotTerminal().driverFor(
        setupOf(rootfsId: "alpine-arm64", installed: const {"alpine-arm64"}),
      ),
      isNull,
    );
  });

  test("iOS runs the emulator's Linux and keeps the CLI cache where the "
      "emulator sees it", () {
    const environment = EmulatedTerminal();
    final terminal = environment.open(setupOf());
    expect(terminal.linux, isA<EmulatedLinux>());
    expect(terminal.cliGuest, isA<IshCliGuest>());
    expect(
      environment.cliCacheRoot(cache: "/cache", dataDir: config.dataDir),
      p.join(config.dataDir, "cli-cache"),
    );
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
    // A build with no proot runs none of what it offers.
    expect(
      const MissingProotLinux("arm64-v8a").runsCommandsWith("alpine"),
      isFalse,
    );
  });
}
