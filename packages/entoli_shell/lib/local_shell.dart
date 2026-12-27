import "dart:async";
import "dart:convert";
import "dart:io";

import "package:file/local.dart";
import "package:flutter/foundation.dart";
import "package:path/path.dart" as p;
import "package:uuid/uuid.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/file_tools.dart";
import "package:entoli_core/model/project_folder.dart" show ProjectFolders;
import "package:entoli_core/model/sandbox_denials.dart";
import "package:entoli_core/model/shell.dart";
import "package:entoli_core/model/formatting.dart" show shellDuration;

import "host_project_folders.dart";
import "sandbox_grants.dart" show MachineSandboxFolders;
import "shell_driver.dart";

const _appImageVars = {"APPIMAGE", "APPDIR", "ARGV0", "OWD"};

/// This process's environment without the AppImage runtime's variables, which
/// describe this app rather than what it starts; Dart cannot unset an inherited
/// variable, so the rest is copied.
Map<String, String> environmentWithoutAppImage() => {
  for (final e in Platform.environment.entries)
    if (!_appImageVars.contains(e.key)) e.key: e.value,
};

/// Runs commands under the [ShellDriver] it is given, each in a shell of its
/// own, the chat's state kept in its workspace; see "Running the commands" in
/// `AGENTS.md` beside this file.
class LocalShell extends Shell {
  LocalShell({
    Map<String, String> Function()? environment,
    ShellDriver? Function({String? project})? driver,
    this.withoutDriver,
  }) : _environment = environment ?? (() => const {}),
       _driver = driver ?? _hostDriver;

  /// What the model is told while there is no driver, where the platform
  /// knows why — Android with no Linux installed — rather than the bare
  /// "no shell".
  final String? withoutDriver;

  /// What the commands run under, read at each command so installing a Linux
  /// reaches the next command rather than the next launch.
  final ShellDriver? Function({String? project}) _driver;

  static ShellDriver? _hostDriver({String? project}) => hostDriver();

  /// Read at each command rather than captured, so a variable added in settings
  /// reaches the next one.
  final Map<String, String> Function() _environment;

  /// Whether `setsid` is there to put a command in a session of its own; a
  /// host without it (macOS) gets the group from bash's job control instead.
  static bool? _hasSetsid;

  /// Starts the shell that runs [script] in a process group of its own, where
  /// the host can make one: `setsid` gives the shell a session (Linux), and a
  /// host without it (macOS) is handed the script wrapped in bash's job
  /// control, the wrapper writing the group's id to [groupFile] for the run to
  /// signal. Answers the process and a future of the id to signal: its own pid
  /// under `setsid`, the group the wrapper made, null where there is none.
  static Future<({Process process, Future<int?> group})> _spawnInGroup(
    List<String> shell, {
    required String script,
    required ({String shell, String host}) groupFile,
    required String cwd,
    required Map<String, String> env,
    bool includeParentEnvironment = true,
  }) async {
    // The cwd is a directory the app lays out and may not be there yet (a
    // project workspace before its first chat, or one deleted from the Files
    // app), and a missing workingDirectory fails with ENOENT that names
    // neither.
    Directory(cwd).createSync(recursive: true);
    final argv = [...shell, "-c"];
    if (includeParentEnvironment &&
        _appImageVars.any(Platform.environment.containsKey)) {
      env = {...environmentWithoutAppImage(), ...env};
      includeParentEnvironment = false;
    }
    if (!Platform.isWindows && _hasSetsid != false) {
      try {
        final process = await Process.start(
          "setsid",
          [...argv, script],
          workingDirectory: cwd,
          environment: env,
          includeParentEnvironment: includeParentEnvironment,
        );
        _hasSetsid = true;
        return (process: process, group: Future<int?>.value(process.pid));
      } on ProcessException {
        _hasSetsid = false;
      }
    }
    // Only bash's job control is made to do this: on another shell without
    // `setsid` the wrapper would hide the command from the kill rather than
    // bring it in reach of it.
    final wrap =
        !Platform.isWindows && p.basename(shell.last).startsWith("bash");
    final process = await Process.start(
      shell.first,
      [
        ...argv.skip(1),
        wrap ? _jobControlScript(script, shell.last, groupFile.shell) : script,
      ],
      workingDirectory: cwd,
      environment: env,
      includeParentEnvironment: includeParentEnvironment,
    );
    return (
      process: process,
      group: wrap
          ? _readGroup(groupFile.host, process)
          : Future<int?>.value(null),
    );
  }

  /// The group id the job-control wrapper writes to [file], as soon as it is
  /// there; null where [process] ends before writing one, or none arrives. A
  /// run that is over wants no group; one that never got one would have a
  /// stop miss what the command spawned, and is logged.
  static Future<int?> _readGroup(String file, Process process) async {
    final written = File(file);
    var exited = false;
    unawaited(process.exitCode.then((_) => exited = true));
    for (var waited = 0; waited <= 1000; waited += 5) {
      int? id;
      try {
        id = int.tryParse(written.readAsStringSync().trim());
      } on PathNotFoundException {
        // The wrapper has not written it yet.
      } on FileSystemException catch (e) {
        logFailure("shell", "could not read a run's process group", e);
        return null;
      }
      // 1 is every process this user may signal.
      if (id != null && id > 1) return id;
      if (exited) return null;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    logFailure("shell", "a run wrote no process group to stop it by");
    return null;
  }

  /// Where each chat's commands stand, for the composer's bar.
  final Map<String, ValueNotifier<String?>> _cwds = {};

  /// Where each chat's commands stand, in the shell's own words — a host path
  /// on the machine, a guest path inside one — and the chats whose directory
  /// is a guest's, which has no host directory to check.
  final Map<String, String> _dirs = {};
  final Set<String> _inGuest = {};

  /// What each chat's shell was last composed of; a change drops what commands
  /// exported, the way a respawn put up a fresh shell for it.
  final Map<String, String> _fingerprints = {};

  /// The chats whose run files a previous process left have been swept.
  final _swept = <String>{};

  @override
  String? standingIn(String cwd) {
    final known = _dirs[cwd];
    if (known != null) {
      if (_inGuest.contains(cwd)) return known;
      return Directory(known).existsSync() ? known : null;
    }
    // The directory may have been left by an earlier session: the state says
    // where it stood and whether it is a guest's, which has no host directory
    // to check.
    final state = _ShellState(cwd: cwd);
    final dir = state.readCwd();
    if (dir == null) return null;
    if (state.readGuest()) return dir;
    return Directory(dir).existsSync() ? dir : null;
  }

  void _stood(String cwd, String dir, {required bool guest}) {
    _dirs[cwd] = dir;
    guest ? _inGuest.add(cwd) : _inGuest.remove(cwd);
    _cwds[cwd]?.value = dir;
  }

  @override
  String get platformDescription {
    final driver = _driver();
    if (driver != null) return driver.description;
    return withoutDriver ??
        "${Platform.operatingSystem} ${Platform.operatingSystemVersion}, "
            "commands run under no shell";
  }

  /// False where there is no shell to offer at all: Android with no Linux, and
  /// a machine whose `PATH` turns up nothing.
  @override
  bool get canRunCommands => _driver() != null;

  @override
  bool get canRunInBackground => canRunCommands;

  /// Where this shell reaches a guest, the home is one directory every project
  /// would share, so a command gets the project workspace as its `HOME`.
  @override
  bool get projectHome => _driver()?.projectHome ?? false;

  /// One expression, beside the shell that reads it: `appDirectories`
  /// composes the desktops' data and cache directories from the same answer.
  static String? machineHomeDir() => Platform.isWindows
      ? Platform.environment["USERPROFILE"] ?? Platform.environment["HOME"]
      : Platform.environment["HOME"];

  /// Null where there is no real user home (Android's app-private storage).
  @override
  String? get machineHome => machineHomeDir();

  /// What `HOME` is for a command here, so the prompt, the file tools and
  /// [composeEnvironment] cannot disagree.
  @override
  String? homeFor(String home) {
    final driver = _driver();
    return (driver?.projectHome ?? false)
        ? driver?.guestRoot ?? home
        : machineHome;
  }

  @override
  String? get guestRoot => _driver()?.guestRoot;

  @override
  Map<String, String> get hostToGuestPaths =>
      _driver()?.hostToGuestPaths ?? const {};

  /// What commands run under on the machine itself: the shell [shellPath]
  /// resolved, whatever this build bundles beside it, and the sentence the
  /// model is told.
  static ShellDriver? hostDriver({
    Toolset? tools,
    String? Function()? shell,
    bool projectHome = false,
    Map<String, String>? environment,
    SandboxHelper? sandboxHelper,
    String? loginPath,
  }) {
    final path = (shell ?? (() => shellPath))();
    if (path == null) return null;
    // The login shell's PATH is the base, under anything the caller layers on:
    // a user-set `PATH` or a project's bin directory still wins.
    final environment0 = loginPath == null
        ? environment
        : {"PATH": loginPath, ...?environment};
    final where =
        "${Platform.operatingSystem} ${Platform.operatingSystemVersion}, "
        "commands run under $path";
    final bundled = tools?.names;
    final description = bundled != null
        ? "$where, with $bundled bundled with the app"
        : where;
    return ShellDriver(
      commandFor: (_, _, {readOnly = const []}) => [path],
      environment: {...?environment0, ...?tools?.environment},
      projectHome: projectHome,
      description: description,
      sandboxHelper: sandboxHelper,
      projectFolders: (shell) =>
          HostProjectFolders(shell, const LocalFileSystem()),
    );
  }

  @override
  SandboxHelper? get driverSandboxHelper => _driver()?.sandboxHelper;

  @override
  late final SandboxFolders sandboxFolders = MachineSandboxFolders(machineHome);

  @override
  ProjectFolders projectFolders({String? project}) =>
      _driver(project: project)?.projectFolders?.call(this) ??
      const ProjectFolders.none();

  /// Per chat, inside the sandbox's grant, so two chats' scratch never meet.
  @override
  String? tmpDirFor(String workspace) => "$workspace/.entoli-tmp";

  @override
  bool get platformIsWindows => Platform.isWindows;

  @override
  ValueListenable<String?>? sessionCwd(String cwd, {String? home}) {
    if (!canRunCommands) return null;
    // Seeding as the host path is deliberate: the first command's trap writes
    // where it really stood, and a guest driver's answer is a guest path.
    return _cwds.putIfAbsent(
      cwd,
      () => ValueNotifier<String?>(standingIn(cwd) ?? cwd),
    );
  }

  @override
  void closeSession(String cwd) {
    _dirs.remove(cwd);
    _inGuest.remove(cwd);
    _fingerprints.remove(cwd);
    _swept.remove(cwd);
    _cwds.remove(cwd)?.dispose();
    _ShellState.clearAt(cwd);
  }

  /// Every command is a shell of its own, so the only state a chat has is what
  /// the last one's trap wrote down: the directory it stood in and the
  /// exports it set. A sub-agent's one-shot carries neither; a confined run
  /// follows the directory and keeps its exports its own.
  @override
  ShellRun start(
    String command, {
    required String cwd,
    required String home,
    required Duration timeout,
    Map<String, String>? environment,
    bool oneShot = false,
    bool restart = false,
    String? project,
    CommandSandbox? sandbox,
    List<String> readOnly = const [],
  }) {
    final driver = _driver(project: project);
    final host = driver?.guestRoot == null;
    final follows = !oneShot;
    final keeps = !oneShot && sandbox == null;
    final argv = driver?.commandFor(cwd, home, readOnly: readOnly) ?? const [];
    final env = _compose(
      home: home,
      cwd: cwd,
      driver: driver,
      environment: environment,
    );
    final state = _ShellState(cwd: cwd, home: home, driver: driver);
    final token = const Uuid().v4();
    if (restart && follows) {
      _dirs.remove(cwd);
      _inGuest.remove(cwd);
      state.clear();
    }
    if (keeps) {
      final fingerprint = _fingerprint(argv, env);
      final stored = _fingerprints[cwd] ?? state.readFingerprint();
      _fingerprints[cwd] = fingerprint;
      // What the shell runs under changed since the last command: what that
      // one exported does not carry over it, as a fresh shell's would not.
      if (stored != fingerprint) {
        if (stored != null) state.clearEnv();
        state.writeFingerprint(fingerprint, guest: !host);
      }
    }
    if (follows && _swept.add(cwd)) state.sweep();
    final run = _OneShotRun(
      command: argv,
      script: follows
          ? "${state.restore(env: keeps)}"
                "${state.capture(env: keeps, token: token)}"
                "$command"
          : command,
      cwd: follows && host ? standingIn(cwd) ?? cwd : cwd,
      timeout: timeout,
      environment: env,
      includeParentEnvironment: driver?.includeParentEnvironment ?? true,
      sandbox: sandbox,
      sandboxHelper: driver?.sandboxHelper,
      readOnly: readOnly,
      state: follows ? state : null,
      token: token,
      groupFile: state.groupFile(token),
    );
    // Registered ahead of the await, so the next command starts where this one
    // left the chat — unless the run was disowned, moved to the background,
    // whose end no longer speaks for where the chat stands.
    if (follows) {
      unawaited(
        run.result.then((r) {
          if (run.disowned) {
            state.discard(token);
            return;
          }
          state.adopt(token, env: keeps, cwd: r.cwd);
          if (r.cwd case final dir?) _stood(cwd, dir, guest: !host);
        }),
      );
    }
    return run;
  }

  /// What respawned a shell once: what it was started with.
  static String _fingerprint(List<String> command, Map<String, String> env) =>
      "${command.join("\u0000")}\u0000${env.entries.map((e) => "${e.key}=${e.value}").join("\u0000")}";

  /// What a command runs under, with the layers in the order they win: the
  /// driver's, then the app's, then a project's, then the workspace variables.
  @visibleForTesting
  static Map<String, String> composeEnvironment({
    required Map<String, String> defaults,
    ShellDriver? driver,
    required String home,
    required String cwd,
    required Map<String, String> app,
    Map<String, String>? project,
  }) => {
    ...defaults,
    ...?driver?.environment,
    // A guest's home is at [guestRoot], not the host path.
    if (driver?.projectHome ?? false) "HOME": driver?.guestRoot ?? home,
    ...app,
    ...?project,
    ...workspaceEnvironment(
      projectWorkspace: home,
      workspace: cwd,
      guestRoot: driver?.guestRoot,
    ),
  };

  Map<String, String> _compose({
    required String home,
    required String cwd,
    required ShellDriver? driver,
    Map<String, String>? environment,
  }) => composeEnvironment(
    defaults: defaultShellEnvironment,
    driver: driver,
    home: home,
    cwd: cwd,
    app: _environment(),
    project: environment,
  );

  /// The shell every command is run under, resolved once; `bash` is preferred
  /// because the prompt's examples are written for it.
  static final String? shellPath = resolveShell();

  @visibleForTesting
  static String? resolveShell({
    String? path,
    bool Function(String)? isExecutable,
    bool? windows,
    Map<String, String>? environment,
  }) {
    final executable = isExecutable ?? LocalShell.isExecutableFile;
    final win = windows ?? Platform.isWindows;
    final env = environment ?? Platform.environment;
    final paths = win ? p.windows : p.posix;
    // WSL's `System32\bash.exe` runs a Linux that cannot take a Windows path.
    final systemRoot = (env["SystemRoot"] ?? r"C:\Windows").toLowerCase();
    final dirs = (path ?? env["PATH"] ?? "")
        .split(listSeparator(windows: win))
        .where(
          (dir) =>
              dir.isNotEmpty &&
              !(win &&
                  (paths.equals(systemRoot, dir.toLowerCase()) ||
                      paths.isWithin(systemRoot, dir.toLowerCase()))),
        )
        .toList();
    for (final name
        in win ? const ["bash.exe", "sh.exe"] : const ["bash", "sh"]) {
      for (final dir in dirs) {
        final candidate = paths.join(dir, name);
        if (executable(candidate)) return candidate;
      }
    }
    final fallbacks = win
        ? [
            for (final root in {env["ProgramFiles"], env["ProgramW6432"]})
              if (root != null) ...[
                paths.join(root, "Git", "bin", "bash.exe"),
                paths.join(root, "Git", "usr", "bin", "bash.exe"),
              ],
            // Git for Windows puts `cmd\git.exe` on PATH, its bash beside.
            for (final dir in dirs)
              if (executable(paths.join(dir, "git.exe")))
                paths.normalize(paths.join(dir, "..", "bin", "bash.exe")),
          ]
        : _fallbacks;
    for (final candidate in fallbacks) {
      if (executable(candidate)) return candidate;
    }
    return null;
  }

  static const _fallbacks = ["/bin/bash", "/system/bin/sh", "/bin/sh"];

  static String listSeparator({bool? windows}) =>
      (windows ?? Platform.isWindows) ? ";" : ":";

  /// Whether [path] is a file this device can start; Windows reports no mode
  /// bits, so there the file being there is the whole of the test.
  static bool isExecutableFile(String path, {bool? windows}) {
    final stat = FileStat.statSync(path);
    if (stat.type != FileSystemEntityType.file) return false;
    return (windows ?? Platform.isWindows) || stat.mode & _anyExecuteBit != 0;
  }

  /// `0o111`: executable by anyone at all, which is as much as this can ask
  /// without knowing which of the three the app is running as.
  static const _anyExecuteBit = 0x49;
}

/// What the flush of a pipe whose writers have gone is worth waiting for.
const _drainGrace = Duration(seconds: 2);

/// How long a stop waits on the interrupt before killing the group.
const _grace = Duration(seconds: 1);

/// The script for a host with no `setsid` (macOS): bash's job control makes
/// the command a process group of its own, and the wrapper writes the group's
/// id to [groupFile] for the run to signal. The command runs in a [shell] of
/// its own — not a subshell of the wrapper — so `$$` in it is the group's
/// leader and not the wrapper. The wrapper waits with stderr quiet, so a job a
/// signal killed does not print bash's notice into the command's output, and
/// re-raises a signal death as that signal, as `setsid` hands the run one;
/// status 130 is left as it is, the shell's own INT trap exiting so.
String _jobControlScript(String script, String shell, String groupFile) {
  final dir = shellQuoted(p.dirname(groupFile));
  return [
    "set -m",
    // Made by the shell, where a guest's path means what it says, and
    // best-effort: a state directory that cannot be made leaves the run with
    // no group rather than failing it.
    "[ -d $dir ] || mkdir -p $dir 2>/dev/null",
    "${shellQuoted(shell)} -c ${shellQuoted(script)} &",
    r"_entoli_group=$!",
    'printf \'%s\\n\' "\$_entoli_group" 2>/dev/null > ${shellQuoted(groupFile)}',
    // Off again before the job ends, or bash reports it finishing on stderr.
    "set +m",
    r'wait "$_entoli_group" 2>/dev/null',
    r"_entoli_code=$?",
    r'if [ "$_entoli_code" -gt 128 ] && [ "$_entoli_code" -ne 130 ]; then',
    r"  trap - EXIT INT TERM",
    r'  kill -s "$(kill -l "$_entoli_code" 2>/dev/null)" $$ 2>/dev/null',
    "fi",
    r'exit "$_entoli_code"',
  ].join("\n");
}

/// Signal a process's group where one was made, falling back to the process
/// itself; Windows has neither groups nor signals, so a kill there is
/// `taskkill /T`.
void _signalGroup(Process process, ProcessSignal signal, {int? group}) {
  if (Platform.isWindows) {
    if (signal == ProcessSignal.sigint) return;
    unawaited(
      Process.run("taskkill", [
        "/T",
        "/F",
        "/PID",
        "${process.pid}",
      ]).then<void>(
        (r) {
          if (r.exitCode != 0) process.kill();
        },
        onError: (Object e) {
          logFailure("shell", "taskkill failed", e);
          process.kill();
        },
      ),
    );
    return;
  }
  if (group != null) {
    try {
      if (Process.killPid(-group, signal)) return;
    } catch (_) {}
  }
  process.kill(signal);
}

/// How much of a running command's output the live view holds: a tail, not
/// the whole.
const _liveWindow = 8192;

String _liveTail(String prior, String piece) {
  var out = prior + piece;
  if (out.length > _liveWindow) {
    out = out.substring(out.length - _liveWindow);
  }
  return out;
}

/// What a chat's shell keeps for the next command: the directory it stood in
/// and the exports it set, in a directory of the chat's workspace, so a guest
/// reaches the same files at the host path bound into it. A run writes what it
/// leaves under a token of its own; the shell takes it as the chat's state
/// once the run has ended, so a command moved to the background — disowned —
/// leaves the chat standing where it was.
class _ShellState {
  _ShellState({required String cwd, String? home, ShellDriver? driver})
    : hostDir = p.join(cwd, ".entoli-shell"),
      shellDir = p.join(
        driver?.guestRoot != null
            ? guestWorkspacePath(driver!.guestRoot!, home ?? cwd, cwd)
            : cwd,
        ".entoli-shell",
      );

  /// The files on the host, which is where the shell writes them.
  final String hostDir;

  /// The same directory in the shell's own words, for the script.
  final String shellDir;

  String get hostCwdFile => p.join(hostDir, "cwd");
  String get hostEnvFile => p.join(hostDir, "env");
  String get _hostFpFile => p.join(hostDir, "fingerprint");
  String get _hostGuestFile => p.join(hostDir, "guest");

  String _shellFile(String name) => p.join(shellDir, name);

  /// A run's file, host side, by suffix: `cwd`, `env` or `group`.
  String _runFile(String token, String suffix) =>
      p.join(hostDir, "$token.$suffix");

  /// Where a run's wrapper writes the id of the process group it made: the
  /// shell's path for the script, the host's for the run to read back.
  ({String shell, String host}) groupFile(String token) =>
      (shell: _shellFile("$token.group"), host: _runFile(token, "group"));

  /// The chat's own files: what a run never writes.
  static const _kept = {"cwd", "env", "fingerprint", "guest"};

  static String? _read(String path, {bool trim = true}) {
    try {
      final file = File(path);
      if (!file.existsSync()) return null;
      final text = file.readAsStringSync();
      final value = trim ? text.trim() : text;
      return value.isEmpty ? null : value;
    } on FileSystemException catch (e) {
      logFailure("shell", "could not read the shell's state", e);
      return null;
    }
  }

  /// Where the last command stood, or null where it wrote nothing.
  String? readCwd() => _read(hostCwdFile);

  /// Where the run [token] finished, or null where it wrote nothing.
  String? readRunCwd(String token) => _read(_runFile(token, "cwd"));

  /// What the shell was last composed of; null before any command.
  String? readFingerprint() => _read(_hostFpFile);

  /// Whether the standing directory is a guest's, which has no host directory
  /// to check.
  bool readGuest() => _read(_hostGuestFile) == "1";

  void writeFingerprint(String fingerprint, {required bool guest}) {
    _write(_hostFpFile, fingerprint);
    _write(_hostGuestFile, guest ? "1" : "0");
  }

  /// The head of a command's script: the exports the last command set and the
  /// directory it stood in. Best-effort — a chat with no state yet starts
  /// where the shell was spawned.
  String restore({required bool env}) {
    final cwdFile = shellQuoted(_shellFile("cwd"));
    final envFile = shellQuoted(_shellFile("env"));
    return [
      "mkdir -p ${shellQuoted(shellDir)} >/dev/null 2>&1",
      if (env) "[ -f $envFile ] && . $envFile >/dev/null 2>&1",
      "[ -f $cwdFile ] && cd -- \"\$(cat $cwdFile)\" >/dev/null 2>&1",
      "",
    ].join("\n");
  }

  /// The traps a command's script ends under: what it leaves, written under
  /// [token] on the way out and on an interrupt — which ends as 130, as a
  /// Ctrl-C to the chat's shell always has.
  String capture({required bool env, required String token}) {
    final body = [
      "pwd > ${shellQuoted(_shellFile("$token.cwd"))} 2>/dev/null",
      if (env)
        "export -p > ${shellQuoted(_shellFile("$token.env"))} 2>/dev/null",
    ].join("; ");
    return "_entoli_state() { $body; }\n"
        "trap _entoli_state EXIT\n"
        "trap '_entoli_state; exit 130' INT\n";
  }

  /// Takes what the run [token] left as the chat's state; its exports only
  /// where the run's are the chat's own.
  void adopt(String token, {required bool env, String? cwd}) {
    if (cwd != null) _write(hostCwdFile, cwd);
    if (env) {
      final exported = _read(_runFile(token, "env"), trim: false);
      if (exported != null) _write(hostEnvFile, exported);
    }
    discard(token);
  }

  /// Drops what the disowned run [token] left.
  void discard(String token) {
    _delete(_runFile(token, "cwd"));
    _delete(_runFile(token, "env"));
  }

  /// Drops run files a process that went left behind.
  void sweep() {
    try {
      final dir = Directory(hostDir);
      if (!dir.existsSync()) return;
      for (final entry in dir.listSync()) {
        final name = p.basename(entry.path);
        if (!_kept.contains(name)) _delete(entry.path);
      }
    } on FileSystemException catch (e) {
      logFailure("shell", "could not sweep the shell's state", e);
    }
  }

  void clearEnv() => _delete(hostEnvFile);

  void clear() {
    _delete(hostCwdFile);
    _delete(hostEnvFile);
    _delete(_hostFpFile);
    _delete(_hostGuestFile);
  }

  /// The state of the chat at [cwd], whose shell closed.
  static void clearAt(String cwd) => _ShellState(cwd: cwd).clear();

  static void _write(String path, String text) {
    try {
      final file = File(path);
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(text);
    } on FileSystemException catch (e) {
      logFailure("shell", "could not write the shell's state", e);
    }
  }

  static void _delete(String path) {
    try {
      final file = File(path);
      if (file.existsSync()) file.deleteSync();
    } on FileSystemException catch (e) {
      logFailure("shell", "could not clear the shell's state", e);
    }
  }
}

/// The failure a run's spawn carries when a sandbox was asked for and could
/// not be built; thrown so [result] completes as a failed command.
class ShellUnavailable implements Exception {
  const ShellUnavailable(this.message);
  final String message;
  @override
  String toString() => message;
}

/// One command in a shell of its own: the chat's command, a confined run, or a
/// sub-agent's one-shot. Nothing outlives it but what its trap wrote down —
/// see [_ShellState].
class _OneShotRun extends ShellRun implements ChunkedRun, DisownableRun {
  _OneShotRun({
    required this.command,
    required this.script,
    required this.cwd,
    required this.timeout,
    required this.environment,
    this.includeParentEnvironment = true,
    this.sandbox,
    this.sandboxHelper,
    this.readOnly = const [],
    this.state,
    this.token = "",
    required this.groupFile,
  }) {
    result = _run().then(_withDenials);
  }

  /// What the command may read and must not write, left out of the
  /// sandbox's refusals: those are the app's own file modes.
  final List<String> readOnly;

  /// [result] naming the writes the sandbox refused; see "Approvals" in
  /// `packages/entoli_core/lib/agent/approvals.md`.
  ShellResult _withDenials(ShellResult result) {
    final sandbox = this.sandbox;
    if (sandbox == null) return result;
    final denied = sandboxDenials(
      const LocalFileSystem(),
      result.output,
      sandbox,
      cwd: result.cwd ?? cwd,
      readOnly: readOnly,
    );
    return denied.isEmpty ? result : result.copyWith(violations: denied);
  }

  /// What to run, ending in a shell; `-c` and the script go on the end, so a
  /// guest's shell and the machine's own look the same below here.
  final List<String> command;

  final String script;
  final String cwd;
  final Duration timeout;
  final Map<String, String> environment;
  final bool includeParentEnvironment;

  /// Where the command leaves what the next one carries on from, and where it
  /// reports the directory it finished in; null for a run that carries
  /// nothing (a sub-agent's one-shot).
  final _ShellState? state;

  /// What the run's trap writes its state under, so the shell adopts it only
  /// while the run is the chat's.
  final String token;

  /// Where a wrapper writes the id of the process group it made, in the
  /// shell's words and on the host; used where the host has no `setsid`.
  final ({String shell, String host}) groupFile;

  /// Set when the caller moved the run to the background: it no longer speaks
  /// for where the chat stands.
  bool disowned = false;

  @override
  void disown() => disowned = true;

  /// The confinement this one command runs under, with the helper that applies
  /// it; both null where there is nothing to apply.
  final CommandSandbox? sandbox;
  final SandboxHelper? sandboxHelper;

  @override
  late final Future<ShellResult> result;

  Process? _process;

  /// The sandbox helper's prefix for this run, released once it ends.
  List<String>? _prefix;

  /// The id to signal the command's whole group by: the shell's own pid under
  /// `setsid`, or the group bash's job control made.
  late final Future<int?> _group;

  bool _interrupted = false;
  bool _timedOut = false;
  bool _exited = false;
  bool _escalated = false;
  Timer? _escalate;

  final _chunks = StreamController<String>();

  @override
  Stream<String> get chunks => _chunks.stream;

  /// The live tail of the output, created by the first read of [output].
  ValueNotifier<String?>? _notifier;

  String? _emitted;

  @override
  ValueListenable<String?>? get output =>
      _notifier ??= ValueNotifier<String?>(null);

  @override
  Future<int?> get pid => _pid.future;
  final _pid = Completer<int?>();

  /// A stop is a Ctrl-C first — the shell runs its traps and says where it
  /// stands — and the group is killed if the command ignores it.
  @override
  Future<void> kill() async => _interrupt(byTimeout: false);

  void _interrupt({required bool byTimeout}) {
    if (_interrupted) return;
    _interrupted = true;
    _timedOut = byTimeout;
    final process = _process;
    // Not spawned yet: the run sends it the moment it is.
    if (process == null) return;
    unawaited(_send(process));
  }

  Future<void> _send(Process process) async {
    // No Ctrl-C to send on Windows, so the interrupt is the kill.
    if (Platform.isWindows) {
      await _killTree();
      return;
    }
    _signalGroup(process, ProcessSignal.sigint, group: await _group);
    _escalate = Timer(_grace, () {
      if (_exited) return;
      _escalated = true;
      unawaited(_killTree());
    });
  }

  Future<ShellResult> _run() async {
    if (command.isEmpty) {
      _pid.complete(null);
      return const ShellResult.failed(
        "No shell was found on this device to execute commands in.",
      );
    }
    final output = StringBuffer();
    Timer? timer;
    try {
      _process = await _spawn();
      final process = _process!;
      // The group's leader where the host makes one: a wrapper is not it, and
      // signalling the wrapper alone stops nothing the command spawned.
      unawaited(
        _group.then((id) {
          if (!_pid.isCompleted) _pid.complete(id ?? process.pid);
        }),
      );
      // Stopped while it was still starting.
      if (_interrupted) unawaited(_send(process));
      // Merged in the shell rather than here: two Dart streams arrive in
      // whatever order the pipes flush.
      final reading = process.stdout
          .transform(const Utf8Decoder(allowMalformed: true))
          .listen((chunk) {
            _emit(output, chunk);
          });
      // The confinement's own stderr, before any shell runs to merge its own: a
      // ruleset that failed to come up prints why, the model's only lead.
      process.stderr
          .transform(const Utf8Decoder(allowMalformed: true))
          .listen((chunk) => _emit(output, chunk));
      // Asked for here rather than below: `asFuture` replaces the done handler,
      // so one asked for after the pipe has closed never completes at all.
      final drained = reading.asFuture<void>();

      timer = Timer(timeout, () => _interrupt(byTimeout: true));
      final code = await process.exitCode;
      _exited = true;
      _escalate?.cancel();
      // A stopped or timed-out run takes its group with it now: a child that
      // ignored the Ctrl-C would otherwise go on running. A child in a session
      // of its own holds stdout after the group is killed, so the rest is
      // bounded.
      if (_interrupted) await _killTree();
      await drained.timeout(_drainGrace, onTimeout: () {});
      await reading.cancel();
      return ShellResult(
        returnCode: code,
        output: output.toString(),
        cwd: state?.readRunCwd(token),
        timedOut: _timedOut,
        exceptionInfo: !_interrupted
            ? null
            : _timedOut
            ? "The command timed out after ${shellDuration(timeout)} and was "
                  "${_escalated ? "killed" : "interrupted"}. Anything it "
                  "printed before that is above."
            : _escalated
            ? "The command was interrupted and killed."
            : "The command was interrupted.",
      );
    } on ShellUnavailable catch (e) {
      // Fail-closed has its own words: a confinement that did not happen is not
      // a spawn error, and the reason is what the model rewrites around.
      logFailure("sandbox", "a confined command was not run", e.message);
      return ShellResult.failed(e.message, output: output.toString());
    } catch (e) {
      return ShellResult.failed(
        "An error occurred while executing the command: $e",
        output: output.toString(),
      );
    } finally {
      timer?.cancel();
      _escalate?.cancel();
      final prefix = _prefix;
      final helper = sandboxHelper;
      if (prefix != null && helper is ReleasingSandboxHelper) {
        await helper.release(prefix);
      }
      _ShellState._delete(groupFile.host);
      if (!_pid.isCompleted) _pid.complete(null);
      if (!_chunks.isClosed) unawaited(_chunks.close());
    }
  }

  Future<Process> _spawn() async {
    // Its input is nothing, since a pipe nobody writes to never ends and a
    // command that reads it waits for the timeout.
    final body = "exec 2>&1 </dev/null\n$script";
    var shell = command;
    // The sandboxed shape: the helper's prefix goes ahead of the shell, so the
    // subshell and everything it execs is confined from its first instruction.
    var confined = environment;
    if (sandbox != null) {
      final prefix = sandboxHelper == null
          ? null
          : await sandboxHelper!.prefixFor(
              sandbox!,
              environment: environment,
              cwd: cwd,
            );
      if (prefix == null) {
        throw const ShellUnavailable(
          "No sandbox is available on this machine "
          "to run this command confined, so it was not run.",
        );
      }
      // The helper refuses a grant to a directory that is not there, so the tmp
      // the ruleset names is made before the spawn.
      final tmp = sandbox!.tmp;
      if (tmp != null) {
        Directory(tmp).createSync(recursive: true);
        confined = {...environment, "TMPDIR": tmp};
      }
      // The helper's prefix, then the driver's whole shell argv.
      shell = [...prefix, ...command];
      _prefix = prefix;
    }
    final started = await LocalShell._spawnInGroup(
      shell,
      script: body,
      groupFile: groupFile,
      cwd: cwd,
      env: confined,
      includeParentEnvironment: includeParentEnvironment,
    );
    _group = started.group;
    return started.process;
  }

  /// Kill the whole process group where we made one: a timed-out `npm install`
  /// that only loses its shell keeps downloading.
  Future<void> _killTree() async {
    final process = _process;
    if (process == null) return;
    _signalGroup(process, ProcessSignal.sigkill, group: await _group);
  }

  /// [chunk] as the run keeps it: the whole in [output], the live tail, and a
  /// copy for a listener that wants one.
  void _emit(StringBuffer output, String chunk) {
    output.write(chunk);
    if (_chunks.hasListener) _chunks.add(chunk);
    _publish(chunk);
  }

  /// What reaches the live view is [_liveTail]'s answer alone: there is no
  /// sentinel in a run of its own.
  void _publish(String chunk) {
    final notifier = _notifier;
    if (notifier == null) return;
    _emitted = _liveTail(_emitted ?? "", chunk);
    notifier.value = _emitted;
  }
}
