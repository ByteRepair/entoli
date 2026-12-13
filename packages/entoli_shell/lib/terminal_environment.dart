import "dart:io";

import "package:entoli_core/model/builtin_project.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/confinement.dart";
import "package:entoli_core/model/models.dart" show CompletionKind;
import "package:entoli_core/model/rootfs.dart";
import "package:entoli_core/model/rootfs_store.dart";
import "package:entoli_core/model/shell.dart";
import "package:path/path.dart" as p;

import "cli_guest.dart";
import "ish_pipe.dart";
import "ish_shell.dart";
import "landlock.dart";
import "local_shell.dart";
import "proot.dart";
import "seatbelt.dart";
import "shell_driver.dart";

/// Where a device's commands run: the machine's own shell, a Linux under
/// proot, or a Linux under the emulator. An app lists the environments it
/// carries, and the first that [runsHere] is opened once per launch.
abstract class TerminalEnvironment {
  const TerminalEnvironment();

  /// Whether this device can run it.
  bool get runsHere;

  /// What commands run in on this device, built from [setup].
  Terminal open(TerminalSetup setup);

  /// What keeps its commands in while no Linux is picked.
  Confinement get confinement;

  /// Where the CLI programs and their sessions' folders are kept.
  String cliCacheRoot({required String cache, required String dataDir}) =>
      cache;
}

/// The environments an app runs on when it names none of its own: the
/// emulator on iOS, proot on Android, the machine's own shell elsewhere.
const builtInTerminals = <TerminalEnvironment>[
  EmulatedTerminal(),
  ProotTerminal(),
  HostTerminal(),
];

/// An environment opened on this device: the Linux it offers, the shell turns
/// run in, and where a CLI provider's program runs.
class Terminal {
  const Terminal({required this.linux, required this.shell, this.cliGuest});

  final LinuxHost linux;
  final Shell shell;

  /// Null where a CLI provider has nowhere to run.
  final CliGuest? cliGuest;
}

/// What an environment is opened with. The settings are read per command
/// rather than once: a Linux installed from the Terminal page reaches the next
/// command, and one deleted stops being where commands run without a restart.
class TerminalSetup {
  const TerminalSetup({
    required this.config,
    required this.environment,
    required this.rootfsId,
    required this.rootfsStore,
    this.tools,
    this.abi,
    this.loginPath,
    this.byteRepairBinDir,
    this.hostToolsDir,
  });

  final AppConfig config;

  /// The command variables Settings holds.
  final Map<String, String> Function() environment;

  /// The Linux the Terminal page has picked.
  final String? Function() rootfsId;

  final RootfsStore rootfsStore;

  /// What this build ships beside the machine's own commands.
  final Toolset? tools;

  /// The device's ABI, which only Android answers.
  final String? abi;

  /// The login shell's PATH, captured once per run (`captureLoginPath`).
  final String? loginPath;

  /// Where a built-in project's fetched tools are, on a desktop.
  final String? byteRepairBinDir;

  /// Where the tools an emulated guest hands the host live: `HostTools`.
  final String? hostToolsDir;
}

/// A desktop: commands run in the machine's own shell, confined by Landlock
/// on Linux and Seatbelt on macOS.
class HostTerminal extends TerminalEnvironment {
  const HostTerminal();

  @override
  bool get runsHere => !Platform.isAndroid && !Platform.isIOS;

  @override
  Confinement get confinement => Platform.isLinux
      ? Confinement.landlock
      : Platform.isMacOS
      ? Confinement.seatbelt
      : Confinement.none;

  @override
  Terminal open(TerminalSetup setup) => Terminal(
    linux: const NoLinux(),
    shell: LocalShell(
      environment: setup.environment,
      driver: ({String? project}) => driverFor(setup, project: project),
    ),
    cliGuest: HostCliGuest(loginPath: setup.loginPath),
  );

  /// What the next command runs under. A built-in project's setup tools go
  /// ahead of the login PATH for that project's turns alone; a user-set `PATH`
  /// in the command environment still wins over both.
  ShellDriver? driverFor(TerminalSetup setup, {String? project}) {
    final bin = setup.byteRepairBinDir;
    final ownsTools =
        project != null &&
        builtinProjectOf(project)?.requiresSetup == true &&
        bin != null;
    return LocalShell.hostDriver(
      tools: setup.tools,
      environment: ownsTools
          ? {
              "PATH":
                  "$bin${LocalShell.listSeparator()}"
                  "${setup.loginPath ?? Platform.environment["PATH"] ?? ""}",
            }
          : null,
      sandboxHelper: Platform.isLinux
          ? LandlockSandboxHelper(cacheDir: landlockCacheDir(setup.config))
          : Platform.isMacOS
          ? SeatbeltSandboxHelper()
          : null,
      // A desktop launch's inherited PATH misses what the user's profile adds
      // (`~/.local/bin`); null leaves the inherited one standing.
      loginPath: setup.loginPath,
    );
  }
}

/// Android: commands run in the picked Linux under the proot this build
/// carries. Android's own shell is not offered: it has no /bin, its toybox is
/// not what the model expects, and the CLIs and package installs everything
/// else leans on live in the Linux. With none installed there is no terminal,
/// and the first-run setup is what installs one.
class ProotTerminal extends TerminalEnvironment {
  const ProotTerminal();

  @override
  bool get runsHere => Platform.isAndroid;

  @override
  Confinement get confinement => Confinement.appSandbox;

  @override
  Terminal open(TerminalSetup setup) {
    final abi = setup.abi;
    final proot = setup.tools?.proot;
    if (abi == null || proot == null) {
      // A fault of the APK, which the Terminal page says rather than
      // describing a device that cannot run one.
      return Terminal(
        linux: MissingProotLinux(abi ?? ""),
        shell: LocalShell(
          environment: setup.environment,
          driver: ({String? project}) => null,
          withoutDriver: _noLinux,
        ),
      );
    }
    return Terminal(
      linux: ProotLinux(abi),
      shell: LocalShell(
        environment: setup.environment,
        driver: ({String? project}) => driverFor(setup, project: project),
        withoutDriver: _noLinux,
      ),
      cliGuest: ProotCliGuest(
        proot: proot,
        store: setup.rootfsStore,
        rootfsId: setup.rootfsId,
      ),
    );
  }

  static const _noLinux =
      "Android, with no Linux installed. Install one from the Terminal "
      "settings to run commands.";

  /// What the next command runs under: the picked Linux where it is
  /// installed, else nothing.
  ShellDriver? driverFor(TerminalSetup setup, {String? project}) {
    final proot = setup.tools?.proot;
    final rootfs = rootfsById(setup.rootfsId());
    final rootfsDir = rootfs == null
        ? null
        : setup.rootfsStore.directoryOfSync(rootfs.id);
    if (proot == null || rootfs == null || rootfsDir == null) return null;
    final config = setup.config;
    // proot refuses a binding whose host path is missing ("can't sanitize
    // binding"), and a project's skill dirs exist only after a setup or a
    // first turn. The default project's two are always there.
    String? bindIfThere(String path) =>
        Directory(path).existsSync() ? path : null;
    return prootDriver(
      proot: proot,
      rootfs: rootfs,
      rootfsDir: rootfsDir,
      defaultSkillsBundledDir: config.bundledSkillsDir(),
      defaultUserSkillsDir: config.promptsDir(CompletionKind.skill),
      projectSkillsBundledDir: project == null
          ? null
          : bindIfThere(config.bundledSkillsDir(project: project)),
      projectUserSkillsDir: project == null
          ? null
          : bindIfThere(
              config.promptsDir(CompletionKind.skill, project: project),
            ),
      abi: setup.abi,
    );
  }
}

/// iOS: commands run in the picked Linux under the iSH emulator, driven
/// through FFI, since iOS denies a child process. The guest boots once, so a
/// swap after the first command is refused until a restart. See
/// ios/AGENTS.md.
class EmulatedTerminal extends TerminalEnvironment {
  const EmulatedTerminal();

  @override
  bool get runsHere => Platform.isIOS;

  @override
  Confinement get confinement => Confinement.appSandbox;

  /// Inside the data directory: the emulator sees that at its own path and
  /// nothing else of the host.
  @override
  String cliCacheRoot({required String cache, required String dataDir}) =>
      p.join(dataDir, "cli-cache");

  @override
  Terminal open(TerminalSetup setup) {
    final dataDir = setup.config.dataDir;
    String? rootfsDir() {
      final rootfs = const EmulatedLinux().offered(setup.rootfsId());
      return rootfs == null
          ? null
          : setup.rootfsStore.directoryOfSync(rootfs.id);
    }

    return Terminal(
      linux: const EmulatedLinux(),
      shell: IshShell(
        rootfsDir: () => rootfsDir() ?? "",
        dataDir: dataDir,
        environment: setup.environment,
        hostToolsDir: setup.hostToolsDir,
        transport: IshWorker.new,
        platformDescription: () => rootfsDir() != null
            ? rootfsById(setup.rootfsId())!.describe(EmulatedLinux.key)
            : "iOS, with no Linux installed. Install one from the Terminal "
                  "settings to run commands.",
      ),
      cliGuest: IshCliGuest(rootfsDir: rootfsDir, dataDir: dataDir),
    );
  }
}

/// Where the Landlock helper is compiled: the data directory rather than the
/// OS cache, so a cache clear does not cost the compile again.
String landlockCacheDir(AppConfig config) => p.join(config.dataDir, "landlock");
