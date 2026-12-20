import "dart:io";

import "package:path/path.dart" as p;

import "local_shell.dart";

/// A program looked for on a `PATH`, as the operating system starts it:
/// a path is taken as it is, a bare name is looked for in each directory.
class ExecutableOnPath {
  ExecutableOnPath(
    this.command,
    Map<String, String> environment, {
    bool? windows,
    String? directory,
  }) : path = environment["PATH"] ?? "",
       _pathext = environment["PATHEXT"] ?? ".EXE;.CMD;.BAT",
       _windows = windows ?? Platform.isWindows,
       _directory = directory ?? Directory.current.path;

  /// The program: a path, or a bare name to look for on [path].
  final String command;

  /// The directories to search, separated by `:` or `;` on Windows.
  final String path;

  final String _pathext;
  final bool _windows;

  /// Where a relative [command] or relative entry of [path] is resolved:
  /// the directory the program will start in.
  final String _directory;

  /// [command] as a path to start, or null where there is no such executable
  /// file. A command that names a path is not completed with an extension.
  String? locate() {
    if (_namesPath) {
      final file = _resolve(command);
      return _runnable(file) ? file : null;
    }
    final extensions = _windows
        ? [..._pathext.toLowerCase().split(";").where((e) => e.isNotEmpty), ""]
        : const [""];
    final separator = LocalShell.listSeparator(windows: _windows);
    for (final entry in path.split(separator)) {
      if (entry.isEmpty && _windows) continue;
      final dir = entry.isEmpty ? _directory : _resolve(entry);
      for (final extension in extensions) {
        final candidate = p.join(dir, "$command$extension");
        if (_runnable(candidate)) return candidate;
      }
    }
    return null;
  }

  String _resolve(String file) => p.isAbsolute(file)
      ? p.normalize(file)
      : p.normalize(p.join(_directory, file));

  bool _runnable(String file) =>
      LocalShell.isExecutableFile(file, windows: _windows);

  bool get _namesPath =>
      command.contains("/") || (_windows && command.contains("\\"));
}
