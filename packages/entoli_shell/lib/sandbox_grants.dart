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
}) {
  final candidates = <String>[
    if (home != null) ...[
      p.join(home, ".cache"),
      p.join(home, "Library", "Caches"),
      p.join(home, "Library", "Developer", "Xcode", "DerivedData"),
      p.join(home, ".pub-cache"),
      p.join(home, ".dartServer"),
      p.join(home, ".dart-tool"),
      p.join(home, ".flutter"),
      p.join(home, ".flutter-devtools"),
      p.join(home, ".npm"),
      p.join(home, ".yarn"),
      p.join(home, ".pnpm-store"),
      p.join(home, ".bun", "install", "cache"),
      p.join(home, ".cargo", "registry"),
      p.join(home, ".cargo", "git"),
      p.join(home, ".rustup", "tmp"),
      p.join(home, ".gradle"),
      p.join(home, ".m2", "repository"),
      p.join(home, "go", "pkg", "mod"),
      p.join(home, ".cocoapods"),
    ],
    ?environment["PUB_CACHE"],
    ?environment["GOMODCACHE"],
    ?environment["npm_config_cache"],
    ?environment["CARGO_HOME"],
    ?_flutterCache(path),
  ];
  final seen = <String>{};
  return [
    for (final dir in candidates)
      if (Directory(dir).existsSync() && seen.add(p.normalize(dir)))
        p.normalize(dir),
  ];
}

/// The `bin/cache` of the Flutter SDK first on [path], resolved through the
/// symlink a package manager puts on `PATH`; Flutter writes its engine stamp
/// there on every run.
String? _flutterCache(String path) {
  for (final dir in path.split(Platform.isWindows ? ";" : ":")) {
    if (dir.isEmpty) continue;
    final link = File(
      p.join(dir, Platform.isWindows ? "flutter.bat" : "flutter"),
    );
    if (!link.existsSync()) continue;
    try {
      final real = link.resolveSymbolicLinksSync();
      final cache = p.join(p.dirname(real), "cache");
      return Directory(cache).existsSync() ? cache : null;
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
List<String> findToolchainHomes({required String? home}) {
  if (home == null) return const [];
  return [
    for (final dir in [
      p.join(home, ".local", "share", "uv"),
      p.join(home, ".rustup"),
    ])
      if (Directory(dir).existsSync()) dir,
  ];
}

/// The machine's own temp folders, which every confined command may write:
/// `/private/tmp` and the per-user folder `getconf DARWIN_USER_TEMP_DIR`
/// names on macOS, `/tmp` and `/var/tmp` on Linux, since `mktemp` and bash
/// here documents do not ask `TMPDIR`.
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
  return const [];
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
  List<String> toolchainHomes() => findToolchainHomes(home: home);

  @override
  Future<List<String>> systemTemps() => _systemTempsOnce();

  @override
  List<String> gitDirs(Iterable<String> dirs, List<String> granted) =>
      repositoryGitDirs(const LocalFileSystem(), dirs, granted);
}
