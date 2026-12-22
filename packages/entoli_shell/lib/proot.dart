import "dart:ffi" show Abi;
import "dart:io" show Platform;

import "package:entoli_core/model/file_tools.dart";
import "package:entoli_core/model/rootfs.dart";
import "package:entoli_core/model/rootfs_store.dart";
import "package:entoli_core/model/shell.dart";
import "package:entoli_core/agent/llm/llm_client.dart" show LlmException;

import "cli_guest.dart" show CliProcess, LinuxCliGuest, launchProcess;
import "shell_driver.dart";

/// How a command is run inside a downloaded Linux; pure over paths, so it can
/// be pinned by a test on a machine with no Android on it.
ShellDriver prootDriver({
  required Proot proot,
  required Rootfs rootfs,
  required String rootfsDir,
  required String defaultSkillsBundledDir,
  required String defaultUserSkillsDir,
  String? projectSkillsBundledDir,
  String? projectUserSkillsDir,
  String? abi,
}) {
  // Default's skills are the base set; a project's override same-named ones,
  // bound at distinct paths so both stay reachable.
  final binds = <String>[];
  final hostToGuest = <String, String>{};
  void bind(String host, String guest) {
    binds.add("-b");
    binds.add("$host:$guest");
    hostToGuest[host] = guest;
  }

  bind(defaultSkillsBundledDir, "/opt/skills-bundled");
  bind(defaultUserSkillsDir, "/opt/skills");
  if (projectSkillsBundledDir != null) {
    bind(projectSkillsBundledDir, "/opt/skills-bundled-project");
  }
  if (projectUserSkillsDir != null) {
    bind(projectUserSkillsDir, "/opt/skills-project");
  }

  return ShellDriver(
    commandFor: (cwd, home, {readOnly = const []}) => _prootCommand(
      proot,
      rootfsDir,
      readOnly: readOnly,
      binds: [
        // The project workspace at a clean guest path, not its own Android
        // path; the rest of the device is not there.
        "-b", "$home:$guestHome",
        // Skills need a real base directory so their scripts run, bound at
        // clean paths so the model is told those, not the host's.
        ...binds,
        // At their own host paths, so the path the model is told of an
        // attachment is one answer whichever shell it runs in.
        for (final dir in readOnly)
          if (!hostToGuest.containsKey(dir)) ...["-b", "$dir:$dir"],
      ],
      // The guest path of the chat workspace, not "." — proot stores -w as
      // the guest cwd, and "." resolves against the guest root, not the
      // host's working directory.
      cwd: guestWorkspacePath(guestHome, home, cwd),
      argv: const ["/bin/sh"],
    ),
    environment: {
      ..._loaderEnvironment(proot),
      "PATH": guestPath,
      "LANG": "C.UTF-8",
    },
    projectHome: true,
    guestRoot: guestHome,
    includeParentEnvironment: false,
    hostToGuestPaths: hostToGuest,
    description:
        "${rootfs.describe(abi)}, in which ${rootfs.packageManager} "
        "installs anything else you need. Your home directory (~) is the "
        "project workspace, and the rest of the device is not there. "
        "It is running under proot on ${Platform.operatingSystem} "
        "${Platform.operatingSystemVersion}, so filesystem-heavy commands are "
        "slower than they look",
  );
}

/// [argv] run as a program of the Linux at [rootfsDir] rather than as a
/// shell, with each of [shared] bound at its own host path, so a path the app
/// hands the program is one answer inside the guest and out.
///
/// It runs in [cwd], which must be under one of [shared].
({List<String> command, Map<String, String> environment}) prootProgram({
  required Proot proot,
  required String rootfsDir,
  required List<String> shared,
  required String cwd,
  required List<String> argv,
}) => (
  command: _prootCommand(
    proot,
    rootfsDir,
    binds: [
      for (final dir in shared) ...["-b", "$dir:$dir"],
    ],
    cwd: cwd,
    argv: argv,
  ),
  environment: _loaderEnvironment(proot),
);

/// proot over [rootfsDir]: what every start shares around [binds], then [cwd]
/// and [argv], so the shell and a CLI's program run under the same proot.
List<String> _prootCommand(
  Proot proot,
  String rootfsDir, {
  List<String> readOnly = const [],
  required List<String> binds,
  required String cwd,
  required List<String> argv,
}) => [
  proot.binary,
  "-r", rootfsDir,
  "--kill-on-exit",
  "--link2symlink",
  // Root to the guest, which a package install wants and which is still the
  // app's own uid to the kernel.
  "-0",
  // What [readOnly] names is read-only on disk, and the fake root `-0` grants
  // would otherwise write through that; our patch to proot stops it.
  for (final dir in readOnly) ...["--read-only", dir],
  "-b", "/dev",
  "-b", "/proc",
  "-b", "/sys",
  ...binds,
  "-b", "${proot.tmpDir}:/tmp",
  "-b", "${proot.resolvConf}:/etc/resolv.conf",
  "-w", cwd,
  ...argv,
];

Map<String, String> _loaderEnvironment(Proot proot) => {
  "PROOT_LOADER": proot.loader,
  if (proot.loader32 != null) "PROOT_LOADER_32": proot.loader32!,
  "PROOT_TMP_DIR": proot.tmpDir,
};

/// Android's Linux as where a CLI's program runs: [prootProgram] over the
/// rootfs the Terminal settings picked, looked up at each start.
class ProotCliGuest extends LinuxCliGuest {
  ProotCliGuest({
    required this.proot,
    required this.store,
    required this.rootfsId,
  });

  final Proot proot;
  final RootfsStore store;
  final String? Function() rootfsId;

  /// The device's own: proot runs the guest's programs natively.
  @override
  Abi get abi => Abi.current();

  /// Started as a process of this device, under proot; on a terminal, under
  /// `script`, a real kernel's pseudo-terminal being what proot has to give.
  @override
  Future<CliProcess> spawn(
    List<String> argv, {
    required String cwd,
    required Map<String, String> environment,
    required List<String> shared,
    required bool terminal,
  }) {
    final rootfs = rootfsById(rootfsId());
    final (:command, environment: own) = prootProgram(
      proot: proot,
      rootfsDir: LinuxCliGuest.installed(
        rootfs == null ? null : store.directoryOfSync(rootfs.id),
      ),
      shared: shared,
      cwd: cwd,
      argv: terminal
          ? LinuxCliGuest.withBrowser(LinuxCliGuest.underScript(argv))
          : argv,
    );
    return launchProcess(
      command.first,
      command.sublist(1),
      workingDirectory: cwd,
      environment: {...environment, ...own},
    );
  }

  /// By the picked Linux's own package manager: `apk` is the one the catalog
  /// has.
  @override
  List<String> install(List<String> packages) =>
      switch (rootfsById(rootfsId())?.packageManager) {
        "apk" => ["apk", "add", "--no-cache", ...packages],
        final other => throw LlmException(
          "Installing ${packages.join(", ")} with ${other ?? "no Linux"} is "
          "not something Entoli knows how to do.",
        ),
      };
}
