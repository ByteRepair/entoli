// Which writes the sandbox refused a command, read off the kernel's own error.
//
// Neither enforcer reports a denial to anyone: Seatbelt logs none for a
// `sandbox-exec` profile nested under another sandbox, and a `log show` costs a
// second or two on every failing command; Landlock answers EACCES with nothing
// logged at all. What both leave behind is the errno, printed by whatever made
// the call: Seatbelt's EPERM and Landlock's EACCES, naming the path. A path
// outside every write the sandbox granted is a write the sandbox refused.
// See "Approvals" in `packages/entoli_core/lib/agent/approvals.md`.

import "package:file/file.dart";
import "package:path/path.dart" as p;

import "shell.dart"
    show CommandSandbox, isTildePath, isWindowsPath, pathInside, realPath;

/// The errno texts a sandbox's refused write prints: Seatbelt's EPERM,
/// Landlock's EACCES and Windows's `Access is denied` (ERROR_ACCESS_DENIED;
/// MSYS tools print the POSIX wording). Case matters: an application's own
/// lowercase "permission denied" is not the kernel's.
final _denied = RegExp(
  r"Operation not permitted|Permission denied|Access is denied",
);

/// The Windows device namespace: a pipe or device, not a file to grant.
final _device = RegExp(r"^\\\\\.\\");

/// A Git Bash drive path: `/c/Users/...` is `C:\Users\...`.
final _msysDrive = RegExp(r"^/([A-Za-z])(?:/(.*))?$");

final _control = RegExp(r"[\x00-\x1f]");

/// A quoted string on the line: the shapes GNU tools, git, Python and Dart
/// put a path in.
final _quoted = RegExp("['\"‘`]([^'\"‘’`\n]+)['\"’`]");

/// How many denials a result names, a build failing on every file in a
/// directory being one fact rather than a thousand.
const _most = 5;

/// The paths [output] says were refused a write that [sandbox] did not grant,
/// in the order printed, at most a handful. Relative paths are read from [cwd],
/// `~` from the sandbox's home. [readOnly] is left out, its denials being the
/// app's own file modes rather than the sandbox, and so is `/dev`.
List<String> sandboxDenials(
  FileSystem fs,
  String output,
  CommandSandbox sandbox, {
  required String cwd,
  List<String> readOnly = const [],
}) {
  if (!_denied.hasMatch(output)) return const [];
  final windows = isWindowsPath(sandbox.workspace) || isWindowsPath(cwd);
  final at = windows ? _unMsys(cwd) : cwd;
  final grants = [...sandbox.writes, ...readOnly];
  late final resolved = [for (final g in grants) realPath(fs, g)];
  bool granted(String path) {
    if (grants.any((g) => pathInside(path, g))) return true;
    final real = realPath(fs, path);
    return resolved.any((g) => pathInside(real, g));
  }

  final found = <String>[];
  final seen = <String>{};
  for (final line in output.split("\n")) {
    final error = _denied.firstMatch(line);
    if (error == null) continue;
    for (final named in _pathsOn(line, error.start)) {
      final path = _absolute(named, at, sandbox.home, windows: windows);
      if (path == null) continue;
      final key = isWindowsPath(path) ? path.toLowerCase() : path;
      if (seen.contains(key) || granted(path)) continue;
      seen.add(key);
      found.add(path);
      if (found.length == _most) return found;
    }
  }
  return found;
}

/// What [line] names as the path its error at [at] is about: the quoted
/// strings on it, or, with none, the field just before the error —
/// `touch: /x/y: Operation not permitted`.
Iterable<String> _pathsOn(String line, int at) {
  final quoted = [for (final m in _quoted.allMatches(line)) m.group(1)!];
  if (quoted.isNotEmpty) return quoted;
  final before = line.substring(0, at).trimRight();
  if (!before.endsWith(":")) return const [];
  final fields = before.substring(0, before.length - 1).split(": ");
  return [fields.last.trim()];
}

/// [named] as an absolute path, or null where it is not one. A name with no
/// slash is left out: `ps: Operation not permitted` and `execvp() of 'ps'`
/// name a program, not a write, and a bare file name is what that looks like.
/// Not `resolveWorkspacePath`: a command's relative path is from where it
/// stood, `..` included, not a file-tool path under the workspace.
String? _absolute(
  String named,
  String cwd,
  String? home, {
  required bool windows,
}) {
  if (!(named.contains("/") || named.contains(r"\"))) return null;
  if (_control.hasMatch(named) || _device.hasMatch(named)) return null;
  // The device files a POSIX helper lets a command open; no folder to grant.
  if (named == "/dev" || named.startsWith("/dev/")) return null;
  final paths = windows ? p.windows : p.context;
  if (isTildePath(named) || named.startsWith(r"~\")) {
    return home == null ? null : paths.normalize(home + named.substring(1));
  }
  final name = windows ? _unMsys(named) : named;
  return paths.normalize(paths.isAbsolute(name) ? name : paths.join(cwd, name));
}

/// A Git Bash `pwd` or error spells a drive as `/c/Users/...`: the Windows
/// path it means is `C:\Users\...`.
String _unMsys(String path) {
  final match = _msysDrive.firstMatch(path);
  if (match == null) return path;
  final rest = (match.group(2) ?? "").replaceAll("/", r"\");
  return "${match.group(1)!.toUpperCase()}:\\$rest";
}
