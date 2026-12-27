import "dart:convert";
import "dart:io";

import "package:file/file.dart" show FileSystem;
import "package:file/local.dart";
import "package:path/path.dart" as p;
import "package:uuid/uuid.dart";
import "package:entoli_core/model/shell.dart";

/// Confinement for one command on Windows: Microsoft's MXC executor, rebuilt
/// with its telemetry removed (`ByteRepair/windows-sandbox`).
///
/// `wxc-exec.exe` runs the command under Windows' Process Security
/// Environment: the ruleset is a JSON request written per command — writes
/// only to the grant, reads over the user's profile folders, localhost alone
/// unless [CommandSandbox.network], and signals and UI the command's own. The
/// helper sits beside the app's exe, where the MSI installs it; `ENTOLI_WXC`
/// names one elsewhere. A missing exe or a failed write answers null, so the
/// command is not run unconfined.
class WindowsSandboxHelper implements SandboxHelper {
  WindowsSandboxHelper({
    String? executable,
    this.fs = const LocalFileSystem(),
    Map<String, String>? environment,
    Future<ProcessResult> Function(String executable, List<String> arguments)?
    run,
  }) : _named = executable,
       _environment = environment ?? Platform.environment,
       _run = run ?? Process.run;

  /// A `wxc-exec.exe` to use, or null to find it.
  final String? _named;

  /// Where the helper and its policy file are looked up and written.
  final FileSystem fs;

  final Map<String, String> _environment;
  final Future<ProcessResult> Function(String, List<String>) _run;

  Future<bool>? _supported;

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

  /// Whether this host can confine a command: `wxc-exec --probe` answers a
  /// ProcessContainer tier and no error. Asked once, and a probe that cannot
  /// run at all means no.
  Future<bool> supported() => _supported ??= _probe();

  Future<bool> _probe() async {
    final exe = executable;
    if (exe == null) return false;
    try {
      final result = await _run(exe, const ["--probe"]);
      return result.exitCode == 0 && mxcSupported(result.stdout as String);
    } on Exception {
      return false;
    }
  }

  @override
  Future<List<String>?> prefixFor(
    CommandSandbox sandbox, {
    Map<String, String> environment = const {},
    String? cwd,
  }) async {
    final exe = executable;
    final tmp = sandbox.tmp;
    if (exe == null || tmp == null) return null;
    try {
      fs.directory(tmp).createSync(recursive: true);
      final policy = p.join(tmp, "mxc-${const Uuid().v4()}.json");
      final request = mxcRequest(
        sandbox,
        cwd: cwd ?? sandbox.workspace,
        // The executor builds the child's environment from the user's profile
        // block, never from this process's: hand it what an unconfined command
        // would have inherited.
        environment: {..._environment, ...environment, "TMPDIR": tmp},
        readOnly: homeReadOnlyPaths(fs, sandbox.home, sandbox.writes),
      );
      fs.file(policy).writeAsStringSync(jsonEncode(request));
      return [exe, policy, "--"];
    } on Exception {
      return null;
    }
  }
}

/// Whether [probeOutput], the JSON `wxc-exec --probe` prints, says this host
/// can run ProcessContainer: a tier was selected and no error was reported.
bool mxcSupported(String probeOutput) {
  final Object? decoded;
  try {
    decoded = jsonDecode(probeOutput);
  } on FormatException {
    return false;
  }
  if (decoded is! Map) return false;
  final tier = decoded["tier"];
  return tier is String && tier.isNotEmpty && decoded["error"] == null;
}

/// The MXC 1.0.0 request confining [sandbox]: writes only the grant, reads
/// over [readOnly] beside the system folders MXC grants itself, localhost
/// alone unless [CommandSandbox.network], and the profile environment with
/// [environment] layered over it.
Map<String, Object?> mxcRequest(
  CommandSandbox sandbox, {
  required String cwd,
  Map<String, String> environment = const {},
  List<String> readOnly = const [],
}) => {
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
    "egress": {"default": sandbox.network ? "allow" : "deny"},
    "ingress": {
      "default": sandbox.network ? "allow" : "deny",
      "hostLoopback": "allow",
    },
  },
};

/// The folders under [home] a confined command may read: every entry of
/// [home] except one holding a write grant. MXC's baseline already reads
/// Windows, Program Files and ProgramData; the profile is granted per folder
/// because its BaseContainer rules define a writable child of a denied parent
/// but not of a read-only one, so no read grant is an ancestor of a write.
List<String> homeReadOnlyPaths(
  FileSystem fs,
  String? home,
  List<String> writes,
) {
  if (home == null) return const [];
  final dir = fs.directory(home);
  if (!dir.existsSync()) return const [];
  // MXC takes Windows paths regardless of the host this is read on.
  final windows = p.Context(style: p.Style.windows);
  bool holds(String write, String entry) =>
      windows.equals(write, entry) || windows.isWithin(entry, write);
  final found = <String>[];
  try {
    for (final entry in dir.listSync()) {
      if (writes.any((write) => holds(write, entry.path))) continue;
      found.add(entry.path);
    }
  } on FileSystemException {
    return const [];
  }
  found.sort();
  return found;
}
