import "dart:io";

import "package:path/path.dart" as p;

/// A program looked for on a `PATH`, as the operating system starts it:
/// a path is taken as it is, a bare name is looked for in each directory.
class ExecutableOnPath {
  ExecutableOnPath(
    this.command,
    Map<String, String> environment, {
    bool? windows,
  }) : path = environment["PATH"] ?? "",
       _pathext = environment["PATHEXT"] ?? ".EXE;.CMD;.BAT",
       _windows = windows ?? Platform.isWindows;

  /// The program: a path, or a bare name to look for on [path].
  final String command;

  /// The directories to search, separated by `:` or `;` on Windows.
  final String path;

  final String _pathext;
  final bool _windows;

  /// [command] as a path to start, or null where there is no such file.
  /// A command that names a path is not completed with an extension.
  String? locate() {
    if (p.isAbsolute(command) || _namesPath) {
      return File(command).existsSync() ? command : null;
    }
    final extensions = _windows
        ? ["", ..._pathext.toLowerCase().split(";")]
        : const [""];
    for (final dir in path.split(_windows ? ";" : ":")) {
      if (dir.isEmpty) continue;
      for (final extension in extensions) {
        final candidate = p.join(dir, "$command$extension");
        if (File(candidate).existsSync()) return candidate;
      }
    }
    return null;
  }

  bool get _namesPath =>
      command.contains("/") || (_windows && command.contains("\\"));
}
