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

/// Runs commands under the [ShellDriver] it is given, in one persistent shell
/// per chat; see "Running the commands" in `AGENTS.md` beside this file.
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

  /// Without `setsid` a timeout can only kill the shell, leaving whatever it
  /// spawned running.
  static bool? _hasSetsid;

  /// Start a process in its own session where `setsid` is there to make one,
  /// learning by trying it rather than probing first.
  static Future<({Process process, bool ownsGroup})> _spawnInGroup(
    List<String> command,
    String cwd,
    Map<String, String> env, {
    bool includeParentEnvironment = true,
  }) async {
    // The cwd is a directory the app lays out and may not be there yet (a
    // project workspace before its first chat, or one deleted from the Files
    // app), and a missing workingDirectory fails with ENOENT that names
    // neither.
    Directory(cwd).createSync(recursive: true);
    final argv = command.skip(1).toList();
    if (includeParentEnvironment &&
        _appImageVars.any(Platform.environment.containsKey)) {
      env = {...environmentWithoutAppImage(), ...env};
      includeParentEnvironment = false;
    }
    if (_hasSetsid != false && !Platform.isWindows) {
      try {
        final process = await Process.start(
          "setsid",
          [command.first, ...argv],
          workingDirectory: cwd,
          environment: env,
          includeParentEnvironment: includeParentEnvironment,
        );
        _hasSetsid = true;
        return (process: process, ownsGroup: true);
      } on ProcessException {
        _hasSetsid = false;
      }
    }
    final process = await Process.start(
      command.first,
      argv,
      workingDirectory: cwd,
      environment: env,
      includeParentEnvironment: includeParentEnvironment,
    );
    return (process: process, ownsGroup: false);
  }

  /// One persistent shell per chat, keyed by the chat's own directory.
  final Map<String, _Session> _sessions = {};

  /// Where each session is standing, for the composer's bar.
  final Map<String, ValueNotifier<String?>> _cwds = {};

  /// Where each chat's commands stand on the machine, whichever shell ran the
  /// last one; host drivers only, since a guest's `pwd` is a guest path.
  final Map<String, String> _dirs = {};

  @override
  String? standingIn(String cwd) {
    final dir = _dirs[cwd];
    return dir != null && Directory(dir).existsSync() ? dir : null;
  }

  void _stood(String cwd, String dir) {
    _dirs[cwd] = dir;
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
    // Seeding as the host path is deliberate: the session replaces it from its
    // birth, and a guest driver's first marker corrects it.
    return _cwds.putIfAbsent(cwd, () => ValueNotifier<String?>(cwd));
  }

  @override
  void closeSession(String cwd) {
    _dirs.remove(cwd);
    _cwds.remove(cwd)?.dispose();
    _sessions.remove(cwd)?.close();
  }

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
    // A sandboxed command runs in a confined subshell of its own, since the
    // session shell is shared state, but it still follows and reports the
    // chat's directory so a `cd` holds across both kinds of run.
    if (restart) _dirs.remove(cwd);
    final confined = sandbox != null || oneShot;
    if (confined) {
      final driver = _driver(project: project);
      final follows = !oneShot && driver?.guestRoot == null;
      final run = _OneShotRun(
        command: driver?.commandFor(cwd, home, readOnly: readOnly) ?? const [],
        script: command,
        cwd: follows ? standingIn(cwd) ?? cwd : cwd,
        reportsDir: follows,
        timeout: timeout,
        environment: _compose(
          home: home,
          cwd: cwd,
          driver: driver,
          environment: environment,
        ),
        includeParentEnvironment: driver?.includeParentEnvironment ?? true,
        sandbox: sandbox,
        sandboxHelper: driver?.sandboxHelper,
        readOnly: readOnly,
      );
      // Registered ahead of the await, so the next command starts where this
      // one left the chat.
      if (follows) {
        unawaited(
          run.result.then((r) {
            if (r.cwd case final dir?) _stood(cwd, dir);
          }),
        );
      }
      return run;
    }
    return _sessions
        .putIfAbsent(cwd, () => _Session(this, cwd, home, project: project))
        .start(
          command,
          timeout,
          environment: environment,
          restart: restart,
          readOnly: readOnly,
        );
  }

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

String _word(Duration d) =>
    d.inMilliseconds < 1000 ? "${d.inMilliseconds}ms" : "${d.inSeconds}s";

/// What the flush of a pipe whose writers have gone is worth waiting for.
const _drainGrace = Duration(seconds: 2);

/// Signal a process's group where one was made, falling back to the process
/// itself; Windows has neither groups nor signals, so a kill there is
/// `taskkill /T`.
void _signalGroup(Process process, bool ownsGroup, ProcessSignal signal) {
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
  if (ownsGroup) {
    try {
      if (Process.killPid(-process.pid, signal)) return;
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

/// The head of the sentinel that ends a run, before the token; the live view
/// holds it back while it may still be forming.
const _markerPrefix = "\n@@E";

int _partialPrefixAt(String text) {
  for (var n = _markerPrefix.length - 1; n > 0; n--) {
    if (text.endsWith(_markerPrefix.substring(0, n))) return text.length - n;
  }
  return -1;
}

/// One persistent shell: the process, its queue, and the one run waiting on
/// it, since commands are written one at a time.
class _Session {
  _Session(this._shell, this._cwdPath, this._home, {this._project})
    : _displayCwd = _computeDisplayCwd(_shell, _cwdPath, _home);

  final LocalShell _shell;

  /// Where the shell starts, and what a respawn puts it back in.
  final String _cwdPath;

  /// The `HOME` the shell is given.
  final String _home;

  /// The project this session's chats belong to, so the driver can resolve a
  /// per-project rootfs instance for an isolated built-in. Constant for a
  /// session, since a session is keyed by the chat's cwd.
  final String? _project;

  /// The path the composer's cwd bar should show — the guest path where the
  /// shell runs inside one, the host path otherwise. Set once at construction,
  /// used in [_spawn] and [_settleExit] so the bar never flashes the host path.
  final String _displayCwd;

  static String _computeDisplayCwd(LocalShell shell, String cwd, String home) {
    final driver = shell._driver();
    final root = driver?.guestRoot;
    return root != null ? guestWorkspacePath(root, home, cwd) : cwd;
  }

  Process? _process;
  bool _ownsGroup = false;

  /// Where this shell itself is standing, as its last sentinel said — which
  /// lags the chat's directory when a sandboxed run moved it since.
  String? _at;

  /// Whether the driver the last command was written under is the machine
  /// itself, decided where the command was and read by its sentinel: a
  /// guest's `pwd` is a guest path, kept off the chat's machine directory.
  bool _onHost = true;

  /// What the shell was spawned with. A command whose answer differs — a
  /// variable added in settings, a Linux installed or deleted — respawns the
  /// shell cold, which is how the change reaches the next command rather than
  /// the next launch.
  String? _fp;

  /// The marker a run waits for, unique to this shell's life so a command's
  /// output cannot forge it.
  String _marker = "";

  StreamSubscription<String>? _sub;
  Utf8Decoder? _decoder;

  _RunState? _current;

  /// The FIFO. Each command waits its turn, and whatever the wait is — a
  /// respawn, a wedged predecessor — it happens before the line is written.
  Future<void> _queue = Future.value();

  /// How long a stop or a timeout waits on the interrupt before killing.
  static const _grace = Duration(seconds: 1);

  ShellRun start(
    String command,
    Duration timeout, {
    Map<String, String>? environment,
    bool restart = false,
    List<String> readOnly = const [],
  }) {
    final run = _SessionRun(_RunState(timeout), this);
    _queue = _queue.then(
      (_) => _execute(
        run,
        command,
        timeout,
        environment: environment,
        restart: restart,
        readOnly: readOnly,
      ),
    );
    return run;
  }

  Future<void> _execute(
    _SessionRun run,
    String command,
    Duration timeout, {
    Map<String, String>? environment,
    bool restart = false,
    List<String> readOnly = const [],
  }) async {
    final driver = _shell._driver(project: _project);
    // A change in what is bound changes the fingerprint below, so the shell
    // respawns with it.
    final command0 =
        driver?.commandFor(_cwdPath, _home, readOnly: readOnly) ?? const [];
    if (command0.isEmpty) {
      run.state.complete(
        const ShellResult.failed(
          "No shell was found on this device to execute commands in.",
        ),
      );
      return;
    }
    final env = _shell._compose(
      home: _home,
      cwd: _cwdPath,
      driver: driver,
      environment: environment,
    );
    final fp = _fingerprint(command0, env);
    if (restart || _fp != fp) {
      try {
        await _spawn(
          command0,
          env,
          includeParentEnvironment: driver?.includeParentEnvironment ?? true,
        );
      } catch (e) {
        run.state.complete(
          ShellResult.failed("An error occurred while starting the shell: $e"),
        );
        return;
      }
    }
    // A sandboxed run may have moved the chat; the shell follows before the
    // command, so a `cd` stands whichever kind of run made it.
    var line = command;
    _onHost = driver?.guestRoot == null;
    if (_onHost) {
      final want = _shell.standingIn(_cwdPath);
      if (want != null && want != _at) {
        line = "cd -- ${shellQuoted(want)}\n$command";
      }
    }
    final process = _process;
    final state = run.state;
    // Fail a previous run that never completed before overwriting _current, so
    // its timers and interrupts don't target a stale reference.
    if (_current != null && !_current!.done.isCompleted) {
      _failCurrent(
        ShellResult.failed(
          "The shell was interrupted by the next command.",
          output: _current!.output,
        ),
      );
    }
    _current = state;
    state.timeoutTimer = Timer(
      timeout,
      () => _interrupt(state, byTimeout: true),
    );
    try {
      // The whole of the wire protocol: one base64 line, decoded and
      // evaluated by the shell.
      process!.stdin.write("${base64.encode(utf8.encode(line))}\n");
      await process.stdin.flush();
    } catch (e) {
      // A write that fails is a pipe whose other end is gone: the shell is
      // dead, and the next command starts one again.
      _failCurrent(
        ShellResult.failed(
          "An error occurred while executing the command: $e",
          output: state.output,
        ),
      );
    }
  }

  /// What says the shell this is, so a change to any of it respawns it.
  static String _fingerprint(List<String> command, Map<String, String> env) =>
      "${command.join("\u0000")}\u0000${env.entries.map((e) => "${e.key}=${e.value}").join("\u0000")}";

  Future<void> _spawn(
    List<String> command,
    Map<String, String> env, {
    bool includeParentEnvironment = true,
  }) async {
    await _teardown();
    final token = const Uuid().v4();
    _marker = dispatcherMarker(token);
    final argv = [...command.skip(1), "-c", dispatcherScript(token)];
    try {
      // `setsid` execs in place, so the pid it reports is the new group's,
      // which is what a stop kills.
      final started = await LocalShell._spawnInGroup(
        [command.first, ...argv],
        _cwdPath,
        env,
        includeParentEnvironment: includeParentEnvironment,
      );
      _process = started.process;
      _ownsGroup = started.ownsGroup;
    } catch (e) {
      _process = null;
      throw ProcessException(command.first, argv, "$e");
    }
    _fp = _fingerprint(command, env);
    final process = _process!;
    _decoder = const Utf8Decoder(allowMalformed: true);
    _sub = process.stdout
        .transform(_decoder!)
        .listen(_onData, onDone: _settleExit);
    // The pipe outlives the process while an escaped child holds it, so the
    // exit code is the faster report of the shell being gone.
    unawaited(
      process.exitCode.then(
        (_) => Timer(_drainGrace, () {
          if (_process == process) _settleExit();
        }),
      ),
    );
    _at = _cwdPath;
    _shell._cwds[_cwdPath]?.value = _displayCwd;
  }

  void _onData(String chunk) {
    final run = _current;
    if (run == null) return;
    run.chunks.add(chunk);
    run.publish(chunk, marker: _marker);
    // The marker is short and can only be at the end, so the end is all that is
    // looked at.
    if (!run.tail(_marker.length + 8).contains(_marker)) return;
    final buf = run.output;
    final start = buf.lastIndexOf("\n$_marker");
    if (start == -1) return;
    final end = buf.indexOf("@@\n", start);
    if (end == -1) return;
    final line = buf.substring(start + 1, end);
    final rcAt = line.indexOf(" rc=") + " rc=".length;
    final cwdAt = line.indexOf(" cwd=", rcAt);
    if (cwdAt == -1) return;
    final rc = int.tryParse(line.substring(rcAt, cwdAt));
    if (rc == null) return;
    // Only once the whole sentinel parsed, so a partial one loses nothing.
    run.chunks.clear();
    final output = buf.substring(0, start);
    final cwd = line.substring(cwdAt + " cwd=".length);
    _current = null;
    run.timeoutTimer?.cancel();
    _at = cwd;
    if (_onHost) {
      _shell._stood(_cwdPath, cwd);
    } else {
      _shell._cwds[_cwdPath]?.value = cwd;
    }
    run.complete(
      ShellResult(
        returnCode: rc,
        output: output,
        cwd: cwd,
        timedOut: run.timedOut,
        exceptionInfo: run.timedOut
            ? "The command timed out after ${_word(run.timeout)} and was "
                  "interrupted. Anything it printed before that is above."
            : run.interrupted
            ? "The command was interrupted."
            : null,
      ),
    );
    // A timeout's escalation lands here rather than at the end of the grace:
    // the command is done, so the group goes now, shell with it.
    if (run.byTimeout) {
      run.escalateTimer?.cancel();
      _killGroup();
    }
  }

  /// The shell is gone, and whatever run was waiting on it gets its answer
  /// now; the next command starts a shell again.
  void _settleExit() {
    final run = _current;
    if (run != null) {
      _failCurrent(
        ShellResult(
          returnCode: -1,
          output: run.output,
          timedOut: run.timedOut,
          exceptionInfo: run.timedOut
              ? "The command timed out after ${_word(run.timeout)} and was "
                    "killed. Anything it printed before that is above."
              : run.interrupted
              ? "The command was interrupted and killed."
              : "The shell was closed while the command was running. "
                    "It starts again, in its starting directory, on the next command.",
        ),
      );
    }
    _shell._dirs.remove(_cwdPath);
    _shell._cwds[_cwdPath]?.value = _displayCwd;
  }

  /// A stop or a timeout: a `SIGINT` to the group, and a grace past which the
  /// group is killed; a timeout escalates whichever way, a stop only when
  /// unanswered.
  void _interrupt(_RunState run, {required bool byTimeout}) {
    if (run.interrupted) return;
    run.interrupted = true;
    run.byTimeout = byTimeout || run.byTimeout;
    // No Ctrl-C to send on Windows, so the stop is the kill.
    if (Platform.isWindows) {
      _killGroup();
      return;
    }
    final process = _process;
    if (process != null) {
      _signalGroup(process, _ownsGroup, ProcessSignal.sigint);
    }
    run.escalateTimer = Timer(_grace, () {
      if (run.byTimeout || !run.done.isCompleted) _killGroup();
    });
  }

  void _killGroup() {
    final process = _process;
    if (process == null) return;
    _signalGroup(process, _ownsGroup, ProcessSignal.sigkill);
  }

  /// The shell is gone, and [what] is the answer the run standing on its line
  /// gets; the fingerprint goes with it, so the next command starts a shell
  /// again.
  void _failCurrent(ShellResult what) {
    _fp = null;
    final run = _current;
    _current = null;
    if (run != null && !run.done.isCompleted) {
      run.timeoutTimer?.cancel();
      run.escalateTimer?.cancel();
      run.complete(what);
    }
  }

  Future<void> _teardown() async {
    final run = _current;
    if (run != null) {
      _failCurrent(
        ShellResult.failed(
          "The shell was restarted while the command was running.",
          output: run.output,
        ),
      );
    }
    final process = _process;
    final ownsGroup = _ownsGroup;
    _process = null;
    _ownsGroup = false;
    await _sub?.cancel();
    _sub = null;
    if (process != null) {
      _signalGroup(process, ownsGroup, ProcessSignal.sigkill);
    }
  }

  Future<void> close() => _teardown();
}

class _RunState {
  _RunState(this.timeout);

  final Duration timeout;
  bool interrupted = false;
  bool byTimeout = false;

  /// Whether the interrupt that ended it was the timeout's, the one test for
  /// the result's [ShellResult.timedOut] and its wording alike.
  bool get timedOut => interrupted && byTimeout;
  final List<String> chunks = [];
  final Completer<ShellResult> done = Completer();

  /// The tail the live view has been told so far; the whole output stays in
  /// [chunks] for the final result.
  String _emitted = "";
  String _held = "";

  String tail(int length) {
    var out = "";
    for (var i = chunks.length - 1; i >= 0 && out.length < length; i--) {
      out = chunks[i] + out;
    }
    return out;
  }

  String get output => chunks.join("");

  /// What the live view of this run says now: the tail of the output, with any
  /// fragment at its end that could be the sentinel's head held back.
  void publish(String chunk, {required String marker}) {
    if (!watched) return;
    final joined = _held + chunk;
    _held = "";
    var cut = joined.lastIndexOf(_markerPrefix);
    // The pipe may split the head itself — the newline in one chunk, `@@E`
    // in the next — so an end that is the start of it is held too.
    if (cut == -1) cut = _partialPrefixAt(joined);
    String remainder;
    if (cut == -1) {
      remainder = joined;
    } else {
      _held = joined.substring(cut);
      remainder = joined.substring(0, cut);
    }
    if (remainder.isNotEmpty) {
      _emitted = _liveTail(_emitted, remainder.replaceAll(marker, ""));
    }
    liveOutput.value = _emitted.isEmpty ? null : _emitted;
  }

  /// Whether anyone is reading [liveOutput]; a run nobody watches keeps
  /// publishing off.
  bool watched = false;

  final ValueNotifier<String?> liveOutput = ValueNotifier(null);

  /// Guarded: a stop, a close and the sentinel all race for the same run.
  void complete(ShellResult result) {
    if (!done.isCompleted) done.complete(result);
  }

  Timer? timeoutTimer;
  Timer? escalateTimer;
}

class _SessionRun extends ShellRun {
  _SessionRun(this.state, this._session);

  final _RunState state;
  final _Session _session;

  @override
  Future<ShellResult> get result => state.done.future;

  @override
  ValueListenable<String?>? get output {
    // Asking is the watch: before this the session's chunks pay nothing for a
    // view nobody reads.
    state.watched = true;
    return state.liveOutput;
  }

  @override
  Future<void> kill() async {
    _session._interrupt(state, byTimeout: false);
  }
}

/// The failure a one-shot run's spawn carries when a sandbox was asked for and
/// could not be built; thrown so [result] completes as a failed command.
class ShellUnavailable implements Exception {
  const ShellUnavailable(this.message);
  final String message;
  @override
  String toString() => message;
}

/// What a `oneShot` command is: a fresh subshell per command, kept for
/// sub-agents and the platforms a persistent shell would only complicate.
class _OneShotRun extends ShellRun {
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
    this.reportsDir = false,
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

  /// Whether the run reports the directory it finished in, after a marker
  /// unique to the run that is cut from the output.
  final bool reportsDir;
  late final String _dirMarker = "$_dirMarkerPrefix${const Uuid().v4()}@";

  /// What to run, ending in a shell; `-c` and the script go on the end, so a
  /// guest's shell and the machine's own look the same below here.
  final List<String> command;

  final String script;
  final String cwd;
  final Duration timeout;
  final Map<String, String> environment;
  final bool includeParentEnvironment;

  /// The confinement this one command runs under, with the helper that applies
  /// it; both null where there is nothing to apply.
  final CommandSandbox? sandbox;
  final SandboxHelper? sandboxHelper;

  @override
  late final Future<ShellResult> result;

  Process? _process;
  bool _ownsGroup = false;
  bool _killed = false;

  /// The live tail of the output, created by the first read of [output].
  ValueNotifier<String?>? _notifier;

  String? _emitted;

  @override
  ValueListenable<String?>? get output =>
      _notifier ??= ValueNotifier<String?>(null);

  @override
  Future<int?> get pid => _pid.future;
  final _pid = Completer<int?>();

  @override
  Future<void> kill() async {
    _killed = true;
    _killTree();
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
      _pid.complete(process.pid);
      // Merged in the shell rather than here: two Dart streams arrive in
      // whatever order the pipes flush.
      final reading = process.stdout
          .transform(const Utf8Decoder(allowMalformed: true))
          .listen((chunk) {
            output.write(chunk);
            _publish(chunk);
          });
      // The confinement's own stderr, before any shell runs to merge its own: a
      // ruleset that failed to come up prints why, the model's only lead.
      process.stderr.transform(const Utf8Decoder(allowMalformed: true)).listen((
        chunk,
      ) {
        output.write(chunk);
        _publish(chunk);
      });
      // Asked for here rather than below: `asFuture` replaces the done handler,
      // so one asked for after the pipe has closed never completes at all.
      final drained = reading.asFuture<void>();

      timer = Timer(timeout, _killTree);
      final code = await process.exitCode;
      // A child in a session of its own goes on holding stdout after the group
      // is killed, so waiting for the rest of it has to be bounded.
      await drained.timeout(_drainGrace, onTimeout: () {});
      await reading.cancel();
      final (text, dir) = _cutDir(output.toString());
      if (!_killed && timer.isActive) {
        return ShellResult(returnCode: code, output: text, cwd: dir);
      }
      return ShellResult(
        returnCode: -1,
        output: text,
        timedOut: !_killed,
        exceptionInfo: _killed
            ? "The command was interrupted and killed."
            : "The command timed out after ${_word(timeout)} and was killed. "
                  "Anything it printed before that is above.",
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
      if (!_pid.isCompleted) _pid.complete(null);
    }
  }

  /// `exec 2>&1` redirects the shell's own error output and everything it goes
  /// on to spawn, which is what makes the transcript read in order. Its input
  /// is nothing, since a pipe nobody writes to never ends and a command that
  /// reads it waits for the timeout.
  ///
  /// Returns [text] without the directory report, and the directory it named.
  (String, String?) _cutDir(String text) {
    if (!reportsDir) return (text, null);
    final at = text.lastIndexOf("\n$_dirMarker cwd=");
    if (at == -1) return (text, null);
    final end = text.indexOf("@@\n", at);
    if (end == -1) return (text, null);
    final dir = text.substring(at + "\n$_dirMarker cwd=".length, end);
    return (text.substring(0, at) + text.substring(end + 3), dir);
  }

  Future<Process> _spawn() async {
    // The report rides an EXIT trap, which keeps the command's own status as
    // the shell's, so a command that runs `exit` still says where it was.
    final report = !reportsDir
        ? ""
        : "trap 'printf \"\\n$_dirMarker cwd=%s@@\\n\" \"\$(pwd)\"' EXIT\n";
    final body = "exec 2>&1 </dev/null\n$report$script";
    var argv = [...command.skip(1), "-c", body];
    var head = command.first;
    // The sandboxed shape: the helper's prefix goes ahead of the shell, so the
    // subshell and everything it execs is confined from its first instruction.
    var confined = environment;
    if (sandbox != null) {
      final prefix = sandboxHelper == null
          ? null
          : await sandboxHelper!.prefixFor(sandbox!, environment: environment);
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
      // The helper's prefix, then the driver's whole shell argv, with `-c` and
      // the script on the end of it.
      head = prefix.first;
      argv = [...prefix.skip(1), ...command, "-c", body];
    }
    final started = await LocalShell._spawnInGroup(
      [head, ...argv],
      cwd,
      confined,
      includeParentEnvironment: includeParentEnvironment,
    );
    _ownsGroup = started.ownsGroup;
    return started.process;
  }

  /// Kill the whole process group where we made one: a timed-out `npm install`
  /// that only loses its shell keeps downloading.
  void _killTree() {
    final process = _process;
    if (process == null) return;
    _signalGroup(process, _ownsGroup, ProcessSignal.sigkill);
  }

  /// The one-shot run has no sentinel, so what reaches the live view is
  /// [_liveTail]'s answer alone.
  void _publish(String chunk) {
    final notifier = _notifier;
    if (notifier == null) return;
    _emitted = _liveTail(_emitted ?? "", chunk);
    final shown = _emitted!;
    final cut = reportsDir ? shown.lastIndexOf("\n$_dirMarkerPrefix") : -1;
    notifier.value = cut == -1 ? shown : shown.substring(0, cut);
  }
}

/// What a run's directory report starts with; the rest is unique to the run.
const _dirMarkerPrefix = "@@D@";
