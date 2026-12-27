import "dart:io";

import "package:file/file.dart" show FileSystem;
import "package:file/local.dart";
import "package:path/path.dart" as p;
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/git_link.dart" show repositoryGitDir;
import "package:entoli_core/model/shell.dart"
    show SandboxFolders, repositoryRootOf;

/// The caches developer tools write to under the machine user's [home],
/// without which a sandboxed `flutter test` or `npm install` fails; only
/// those that exist are named.
List<String> findToolchainCaches({
  required String? home,
  required String path,
  Map<String, String> environment = const {},
  FileSystem fs = const LocalFileSystem(),
  p.Context? paths,
}) {
  final paths0 = paths ?? p.context;
  final localAppData = environment["LOCALAPPDATA"];
  final appData = environment["APPDATA"];
  final candidates = <String>[
    if (home != null) ...[
      paths0.join(home, ".cache"),
      paths0.join(home, "Library", "Caches"),
      paths0.join(home, "Library", "Developer", "Xcode", "DerivedData"),
      paths0.join(home, ".pub-cache"),
      paths0.join(home, ".dartServer"),
      paths0.join(home, ".dart-tool"),
      paths0.join(home, ".flutter"),
      paths0.join(home, ".flutter-devtools"),
      paths0.join(home, ".npm"),
      paths0.join(home, ".yarn"),
      paths0.join(home, ".pnpm-store"),
      paths0.join(home, ".bun", "install", "cache"),
      paths0.join(home, ".cargo", "registry"),
      paths0.join(home, ".cargo", "git"),
      paths0.join(home, ".rustup", "tmp"),
      paths0.join(home, ".gradle"),
      paths0.join(home, ".m2", "repository"),
      paths0.join(home, "go", "pkg", "mod"),
      paths0.join(home, ".cocoapods"),
      paths0.join(home, ".nuget", "packages"),
    ],
    // Windows tools keep their caches under the profile's AppData folders.
    if (localAppData != null) ...[
      paths0.join(localAppData, "Pub", "Cache"),
      paths0.join(localAppData, "npm-cache"),
      paths0.join(localAppData, "pip", "Cache"),
      paths0.join(localAppData, "uv", "cache"),
      paths0.join(localAppData, "pnpm", "store"),
      paths0.join(localAppData, "Yarn", "Cache"),
      paths0.join(localAppData, "go-build"),
      paths0.join(localAppData, "NuGet", "v3-cache"),
    ],
    if (appData != null) ...[
      paths0.join(appData, "npm-cache"),
      paths0.join(appData, "Pub", "Cache"),
    ],
    ?environment["PUB_CACHE"],
    ?environment["GOMODCACHE"],
    ?environment["npm_config_cache"],
    ?environment["CARGO_HOME"],
    ?_flutterCache(path, fs: fs, paths: paths0),
  ];
  return _existingDirs(candidates, fs: fs, paths: paths0);
}

/// [candidates] that exist, normalised and deduplicated — case-insensitively
/// on Windows, where one folder is one folder whatever its case.
List<String> _existingDirs(
  Iterable<String?> candidates, {
  required FileSystem fs,
  required p.Context paths,
}) {
  final fold = paths.style == p.Style.windows;
  final seen = <String>{};
  final found = <String>[];
  for (final dir in candidates) {
    if (dir == null || dir.isEmpty) continue;
    final normalized = paths.normalize(dir);
    final key = fold ? normalized.toLowerCase() : normalized;
    if (!seen.add(key)) continue;
    if (fs.directory(normalized).existsSync()) found.add(normalized);
  }
  return found;
}

/// The `bin/cache` of the Flutter SDK first on [path], resolved through the
/// symlink a package manager puts on `PATH`; Flutter writes its engine stamp
/// there on every run.
String? _flutterCache(
  String path, {
  required FileSystem fs,
  required p.Context paths,
}) {
  final windows = paths.style == p.Style.windows;
  for (final dir in path.split(windows ? ";" : ":")) {
    if (dir.isEmpty) continue;
    final link = fs.file(paths.join(dir, windows ? "flutter.bat" : "flutter"));
    if (!link.existsSync()) continue;
    try {
      final real = link.resolveSymbolicLinksSync();
      final cache = paths.join(paths.dirname(real), "cache");
      return fs.directory(cache).existsSync() ? cache : null;
    } on FileSystemException {
      return null;
    }
  }
  return null;
}

/// The git directories of the repositories [dirs] stand in, those outside
/// [granted]: only metadata is granted, so a sandboxed `git commit` lands
/// while the tree stays read-only.
List<String> repositoryGitDirs(
  FileSystem fs,
  Iterable<String> dirs,
  List<String> granted,
) {
  bool inGrant(String path) =>
      granted.any((g) => p.equals(g, path) || p.isWithin(g, path));
  final found = <String>{};
  for (final dir in dirs) {
    final at = repositoryRootOf(fs, dir);
    if (at == null) continue;
    final gitDir = repositoryGitDir(fs, at);
    if (gitDir != null && !inGrant(gitDir)) found.add(gitDir);
  }
  return found.toList();
}

/// Where toolchains keep what they download under the machine user's [home],
/// those that exist; nothing on `PATH` is here, since a program swapped there
/// would be run later, unsandboxed, by the user.
List<String> findToolchainHomes({
  required String? home,
  Map<String, String> environment = const {},
  FileSystem fs = const LocalFileSystem(),
  p.Context? paths,
}) {
  final paths0 = paths ?? p.context;
  final localAppData = environment["LOCALAPPDATA"];
  final appData = environment["APPDATA"];
  return _existingDirs(
    <String>[
      if (home != null) ...[
        paths0.join(home, ".local", "share", "uv"),
        paths0.join(home, ".rustup"),
      ],
      if (localAppData != null) paths0.join(localAppData, "uv"),
      if (appData != null) paths0.join(appData, "uv", "data"),
    ],
    fs: fs,
    paths: paths0,
  );
}

/// The machine's own temp folders, which every confined command may write:
/// `/private/tmp` and the per-user folder `getconf DARWIN_USER_TEMP_DIR`
/// names on macOS, `/tmp` and `/var/tmp` on Linux, and the user's `%TEMP%`,
/// `%TMP%` and the system's `%SystemRoot%\Temp` on Windows, since `mktemp`
/// and bash here documents do not ask `TMPDIR`.
///
/// Found once per process — the folders are the user's and do not move — and
/// held as a future, so parallel sub-agents share one `getconf`.
Future<List<String>> systemTemps() => _systemTempsOnce();

Future<List<String>> _systemTempsOnce() => _systemTemps ??= _findSystemTemps();

Future<List<String>>? _systemTemps;

Future<List<String>> _findSystemTemps() async {
  if (Platform.isMacOS) return ["/private/tmp", ?await _darwinUserTemp()];
  if (Platform.isLinux) {
    return [
      for (final dir in const ["/tmp", "/var/tmp"])
        if (Directory(dir).existsSync()) dir,
    ];
  }
  if (Platform.isWindows) {
    return windowsSystemTemps(environment: Platform.environment);
  }
  return const [];
}

/// Windows's own temp folders, those that exist: the user's `%TEMP%` and
/// `%TMP%`, and the `Temp` folder under `%SystemRoot%`.
List<String> windowsSystemTemps({
  required Map<String, String> environment,
  FileSystem fs = const LocalFileSystem(),
  p.Context? paths,
}) {
  final paths0 = paths ?? p.context;
  return _existingDirs(
    <String?>[
      environment["TEMP"],
      environment["TMP"],
      if (environment["SystemRoot"] case final root? when root.isNotEmpty)
        paths0.join(root, "Temp"),
    ],
    fs: fs,
    paths: paths0,
  );
}

/// The per-user temp folder, or null where `getconf` will not say.
Future<String?> _darwinUserTemp() async {
  Object reason;
  try {
    final result = await Process.run("/usr/bin/getconf", [
      "DARWIN_USER_TEMP_DIR",
    ]);
    final out = "${result.stdout}".trim();
    if (result.exitCode == 0 && out.isNotEmpty) return out;
    reason = "getconf exited ${result.exitCode}";
  } on Exception catch (e) {
    reason = e;
  }
  logFailure("sandbox", "the per-user temp folder is not known", reason);
  return null;
}

/// This machine's answer to [SandboxFolders], for a shell whose home is [home].
class MachineSandboxFolders implements SandboxFolders {
  MachineSandboxFolders(this.home);

  final String? home;

  // Looked up afresh on each ask, which the gate makes once a turn: a folder
  // a tool made since is there to grant.
  @override
  List<String> toolchainCaches() => findToolchainCaches(
    home: home,
    path: Platform.environment["PATH"] ?? "",
    environment: Platform.environment,
  );

  @override
  List<String> toolchainHomes() =>
      findToolchainHomes(home: home, environment: Platform.environment);

  @override
  Future<List<String>> systemTemps() => _systemTempsOnce();

  @override
  List<String> gitDirs(Iterable<String> dirs, List<String> granted) =>
      repositoryGitDirs(const LocalFileSystem(), dirs, granted);
}
