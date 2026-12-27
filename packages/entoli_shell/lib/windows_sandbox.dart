import "dart:async";
import "dart:convert";
import "dart:io";

import "package:file/file.dart" show FileSystem;
import "package:file/local.dart";
import "package:path/path.dart" as p;
import "package:uuid/uuid.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/shell.dart";

/// Confinement for one command on Windows: Microsoft's MXC executor, rebuilt
/// with its telemetry removed (`ByteRepair/windows-sandbox`).
///
/// `wxc-exec.exe` runs the command under Windows' Process Security
/// Environment: the ruleset is a JSON request written per command — writes
/// only to the grant, reads over the user's profile, localhost alone unless
/// [CommandSandbox.network], and signals and UI the command's own. The helper
/// sits beside the app's exe, where the MSI installs it; `ENTOLI_WXC` names
/// one elsewhere. A missing exe or a failed write answers null, so the
/// command is not run unconfined.
class WindowsSandboxHelper implements ReleasingSandboxHelper {
  WindowsSandboxHelper({
    String? executable,
    this.fs = const LocalFileSystem(),
    Map<String, String>? environment,
    Future<Process> Function(String executable, List<String> arguments)? start,
    this._probeTimeout = mxcProbeTimeout,
  }) : _named = executable,
       _environment = environment ?? Platform.environment,
       _start = start ?? Process.start;

  /// A `wxc-exec.exe` to use, or null to find it.
  final String? _named;

  /// Where the helper is looked up and the policy file written.
  final FileSystem fs;

  final Map<String, String> _environment;
  final Future<Process> Function(String, List<String>) _start;
  final Duration _probeTimeout;

  /// What the host answered, once it answered.
  bool? _supported;

  /// Where `wxc-exec.exe` is: the named path, `ENTOLI_WXC`, or beside the
  /// running app. Null where none is there.
  String? get executable {
    final override = _named ?? _environment["ENTOLI_WXC"];
    if (override != null && override.isNotEmpty) {
      return fs.file(override).existsSync() ? override : null;
    }
    final beside = p.join(
      p.dirname(Platform.resolvedExecutable),
      "wxc-exec.exe",
    );
    return fs.file(beside).existsSync() ? beside : null;
  }

  /// Whether this host can confine a command: `wxc-exec --probe` answers the
  /// base-container tier and no error. Asked again where the answer could not
  /// be had (no exe yet, a run that failed or timed out).
  Future<bool> supported() async {
    final known = _supported;
    if (known != null) return known;
    final answer = await _probe();
    if (answer != null) _supported = answer;
    return answer ?? false;
  }

  Future<bool?> _probe() async {
    final exe = executable;
    if (exe == null) return null;
    Process? process;
    try {
      process = await _start(exe, const ["--probe"]);
      // The answer arrives on stdout as it exits; a probe past the bound is
      // killed rather than left running behind the app.
      return await _answer(process).timeout(_probeTimeout);
    } on TimeoutException {
      process?.kill();
      logFailure(
        "sandbox",
        "the MXC probe did not answer within "
            "${_probeTimeout.inMilliseconds}ms",
      );
      return null;
    } catch (e) {
      process?.kill();
      logFailure("sandbox", "the MXC probe could not be run", e);
      return null;
    }
  }

  /// What the probe said: the base-container tier and no error, from the exit
  /// code and the JSON it prints.
  Future<bool> _answer(Process process) async {
    // Drained so a chatty probe cannot block on a full pipe.
    unawaited(process.stderr.drain<void>());
    final out = await process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .join();
    final code = await process.exitCode;
    return code == 0 && mxcSupported(out);
  }

  @override
  Future<List<String>?> prefixFor(
    CommandSandbox sandbox, {
    Map<String, String> environment = const {},
    String? cwd,
  }) async {
    final exe = executable;
    if (exe == null) return null;
    try {
      final tmp = sandbox.tmp;
      final home = sandbox.home;
      // Outside the workspace the sandbox grants: the request carries the
      // command's environment, which nothing the model reads should hold.
      final dir = fs.systemTempDirectory.path;
      final policy = p.join(dir, "entoli-mxc-${const Uuid().v4()}.json");
      final request = mxcRequest(
        sandbox,
        cwd: cwd ?? sandbox.workspace,
        // The executor builds the child's environment from the user's profile
        // block, never from this process's: hand it what an unconfined command
        // would have inherited.
        environment: {..._environment, ...environment, "TMPDIR": ?tmp},
        // MXC grants read on the system folders itself; the profile is the
        // read-everywhere of the ruleset, the writes are its grant.
        readOnly: [if (home != null && fs.directory(home).existsSync()) home],
      );
      fs.file(policy).writeAsStringSync(jsonEncode(request));
      return [exe, policy, "--"];
    } on Exception catch (e) {
      logFailure("sandbox", "the MXC policy file could not be written", e);
      return null;
    }
  }

  @override
  Future<void> release(List<String> prefix) async {
    // `wxc-exec` reads the policy as it starts; the file carries the command's
    // environment, so it lives no longer than the run.
    if (prefix.length < 2) return;
    try {
      final file = fs.file(prefix[1]);
      if (file.existsSync()) file.deleteSync();
    } on FileSystemException catch (e) {
      logFailure("sandbox", "the MXC policy file could not be removed", e);
    }
  }
}

/// How long the host probe may run before it is killed and the sandbox is
/// taken as absent.
const mxcProbeTimeout = Duration(seconds: 5);

/// Whether [probeOutput], the JSON `wxc-exec --probe` prints, says this host
/// can run the request: the base-container tier and no error.
bool mxcSupported(String probeOutput) {
  final Object? decoded;
  try {
    decoded = jsonDecode(probeOutput);
  } on FormatException catch (e) {
    logFailure("sandbox", "the MXC probe answered unreadable output", e);
    return false;
  }
  if (decoded is! Map) return false;
  return decoded["tier"] == "base-container" && decoded["error"] == null;
}

/// The MXC 1.0.0 request confining [sandbox]: writes only the grant, reads
/// over [readOnly], localhost alone unless [CommandSandbox.network], and the
/// profile environment with [environment] layered over it.
Map<String, Object?> mxcRequest(
  CommandSandbox sandbox, {
  required String cwd,
  Map<String, String> environment = const {},
  List<String> readOnly = const [],
}) {
  final reach = sandbox.network ? "allow" : "deny";
  return {
    "version": "1.0.0",
    "containment": "processcontainer",
    "lifecycle": {"destroyOnExit": true},
    "process": {
      "cwd": cwd,
      "env": [for (final e in environment.entries) "${e.key}=${e.value}"],
      "inheritDefaultEnv": true,
      // LocalShell's timer owns the timeout, so its wording and its kill stay.
      "timeout": 0,
    },
    "filesystem": {
      "readwritePaths": sandbox.writes,
      if (readOnly.isNotEmpty) "readonlyPaths": readOnly,
    },
    "network": {
      "egress": {"default": reach},
      "ingress": {"default": reach, "hostLoopback": "allow"},
    },
  };
}
