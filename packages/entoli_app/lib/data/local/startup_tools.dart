import "dart:async";
import "dart:ffi" show Abi;
import "dart:io";

import "package:entoli_core/model/background_work.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/shell.dart";
import "package:entoli_shell/entoli_shell.dart" show LocalShell, makeExecutable;
import "package:http/http.dart" as http;
import "package:path/path.dart" as p;

import "../builtin/llm/providers/cli_release.dart";
import "../download.dart";

const _tag = "startup-tools";

/// The programs every turn may count on, gh and Python, put where its
/// commands find them. See "The startup tools" in this directory's AGENTS.md.
abstract class StartupTools {
  const StartupTools();

  /// Installs what is missing. A failure is logged and left to the next
  /// launch, never thrown: nothing waits on this.
  Future<void> install();
}

class NoStartupTools extends StartupTools {
  const NoStartupTools();

  @override
  Future<void> install() async {}
}

/// A desktop's: each program the machine has no working one of, in the app's
/// own [dir], whose `bin` the commands' PATH starts with. uv is there to
/// fetch Python, and for skills that install Python programs.
class HostStartupTools extends StartupTools {
  HostStartupTools(
    this.dir, {
    required String path,
    Abi? abi,
    this.client,
    this.run = Process.run,
  }) : abi = abi ?? Abi.current(),
       _path = path.split(LocalShell.listSeparator());

  /// `<cacheDir>/tools`: [bin], and the Pythons uv keeps.
  final String dir;

  final Abi abi;

  /// The tests'; null is the app's own.
  final http.Client Function()? client;

  final Future<ProcessResult> Function(
    String program,
    List<String> arguments, {
    Map<String, String>? environment,
  })
  run;

  final List<String> _path;

  String get bin => p.join(dir, "bin");

  static const pythonVersion = "3.13";
  static const _scratch = ".download-";

  @override
  Future<void> install() async {
    await _sweep();
    await Future.wait([
      _ensure("gh", ghVersion, () => _fetch(ghReleases[abi])),
      _ensure("uv", uvVersion, () => _fetch(uvReleases[abi])),
    ]);
    // After uv, which fetches it.
    await _ensure("python3", pythonVersion, _installPython);
    await _trimPython();
  }

  /// What a launch that was quit mid-download left.
  Future<void> _sweep() async {
    try {
      final tools = Directory(dir);
      if (!tools.existsSync()) return;
      await for (final entry in tools.list()) {
        if (p.basename(entry.path).startsWith(_scratch)) {
          await entry.delete(recursive: true);
        }
      }
    } on Object catch (e) {
      logFailure(_tag, "could not sweep old downloads", e);
    }
  }

  /// uv links `python` beside `python3`. It goes where the machine has one,
  /// which on Windows is often all it has, and where the app's Python went.
  Future<void> _trimPython() async {
    final installed = _own("python3").existsSync();
    for (final name in const ["python", "python$pythonVersion"]) {
      try {
        final own = _own(name);
        if (FileSystemEntity.typeSync(own.path, followLinks: false) ==
            FileSystemEntityType.notFound) {
          continue;
        }
        if (!installed || await _machineHas(name)) own.deleteSync();
      } on Object catch (e) {
        logFailure(_tag, "could not remove $name", e);
      }
    }
  }

  File _own(String name) => File(p.join(bin, _fileOf(name)));

  /// [install]s [name] where the machine has none that runs, and takes the
  /// app's copy away where it does, so it never shadows the user's own.
  Future<void> _ensure(
    String name,
    String version,
    Future<void> Function() install,
  ) async {
    final stamp = File(p.join(dir, "$name.version"));
    final own = _own(name);
    try {
      if (await _machineHas(name)) {
        if (own.existsSync()) own.deleteSync();
        if (stamp.existsSync()) stamp.deleteSync();
        return;
      }
      if (own.existsSync() &&
          stamp.existsSync() &&
          stamp.readAsStringSync() == version) {
        return;
      }
      await Directory(bin).create(recursive: true);
      await install();
      await stamp.writeAsString(version);
    } on Object catch (e) {
      logFailure(_tag, "could not install $name", e);
    }
  }

  Future<bool> _machineHas(String name) async {
    final found = _onPath(name);
    if (found == null) return false;
    // A Mac without the command line tools has stand-ins here that open an
    // installer window when run.
    if (Platform.isMacOS && p.dirname(found) == "/usr/bin") {
      final tools = await run("/usr/bin/xcode-select", const ["-p"]);
      if (tools.exitCode != 0) return false;
    }
    return _runs(found);
  }

  String? _onPath(String name) => _path
      .where((folder) => folder.isNotEmpty && !p.equals(folder, bin))
      .map((folder) => p.join(folder, _fileOf(name)))
      .where((path) => File(path).existsSync())
      .firstOrNull;

  Future<bool> _runs(String program) async {
    try {
      return (await run(program, const ["--version"])).exitCode == 0;
    } on ProcessException {
      return false;
    }
  }

  Future<void> _fetch(CliFile? file) async {
    if (file == null) throw UnsupportedError("no build for $abi");
    final scratch = await Directory(dir).createTemp(_scratch);
    Future<void> discard() async {
      if (scratch.existsSync()) await scratch.delete(recursive: true);
    }

    await DownloadRun(
      client: client?.call(),
      discard: discard,
      run: (run) async {
        final part = p.join(scratch.path, "part");
        final digest = await run.fetchHashed(
          url: "${file.url}",
          to: part,
          algorithm: file.checksum.algorithm,
        );
        if (!file.checksum.matches(digest)) {
          throw FormatException("${file.url} does not match its checksum");
        }
        final staged = p.join(scratch.path, file.name);
        await file.packing.place(File(part), staged);
        makeExecutable(staged);
        await File(staged).rename(p.join(bin, file.name));
        await discard();
      },
    ).stream.drain<void>();
  }

  /// uv checks what it fetches against the hashes it was built with.
  Future<void> _installPython() async {
    final own = p.join(bin, _fileOf("uv"));
    final uv = File(own).existsSync() ? own : _onPath("uv");
    if (uv == null) throw StateError("there is no uv to fetch it with");
    final result = await run(
      uv,
      const [
        "python",
        "install",
        "--no-config",
        "--default",
        "--force",
        pythonVersion,
      ],
      environment: {
        "UV_PYTHON_INSTALL_DIR": p.join(dir, "python"),
        "UV_PYTHON_BIN_DIR": bin,
      },
    );
    if (result.exitCode != 0) {
      throw ProcessException(uv, const [], "${result.stderr}".trim());
    }
  }

  String _fileOf(String name) => _windows.contains(abi) ? "$name.exe" : name;
}

const _windows = {Abi.windowsArm64, Abi.windowsX64};

/// A phone's: installed by the picked Linux's own package manager, once per
/// Linux.
class GuestStartupTools extends StartupTools {
  GuestStartupTools({
    required this.shell,
    required this.linuxDir,
    required this.workspace,
    required this.background,
  });

  final Shell shell;

  /// The host directory of the picked Linux, null while none is installed.
  final String? Function() linuxDir;

  final String workspace;

  /// iOS would otherwise suspend the install off screen.
  final BackgroundWork background;

  static const command = "apk add --no-cache github-cli python3";

  /// In the Linux's own directory, so it goes when the Linux does. Asking the
  /// guest instead would boot iOS's on every launch.
  static const marker = ".startup-tools";

  Future<void>? _running;

  @override
  Future<void> install() =>
      _running ??= _install().whenComplete(() => _running = null);

  /// Again where another Linux was picked meanwhile.
  Future<void> _install() async {
    String? done;
    var dir = linuxDir();
    while (dir != null && dir != done) {
      await _installIn(dir);
      done = dir;
      dir = linuxDir();
    }
  }

  Future<void> _installIn(String dir) async {
    final done = File(p.join(dir, marker));
    if (done.existsSync()) return;
    unawaited(background.settingUp(true));
    try {
      final result = await shell
          .start(
            command,
            cwd: workspace,
            home: workspace,
            timeout: const Duration(minutes: 10),
            oneShot: true,
          )
          .result;
      if (result.failure case final why?) throw StateError(why);
      await done.writeAsString("");
    } on Object catch (e) {
      logFailure(_tag, "could not install gh and Python in the Linux", e);
    } finally {
      unawaited(background.settingUp(false));
    }
  }
}

const ghVersion = "2.108.0";
const uvVersion = "0.13.17";

/// gh's release by machine. A new version is new hashes, GitHub's `digest`
/// of each asset.
final ghReleases = <Abi, CliFile>{
  Abi.macosArm64: _gh(
    "macOS_arm64.zip",
    "1d64e18a3b08c9c22109179b4c7e71efee59851afdcf36a67f0dbedbb77dc509",
  ),
  Abi.macosX64: _gh(
    "macOS_amd64.zip",
    "6cbee34b495083414c5d24539741b1cd0628ac96f8ee1007ca205f1a4a3f50c4",
  ),
  Abi.linuxArm64: _gh(
    "linux_arm64.tar.gz",
    "46bb1b078dc84ce817b6a14dc1eeb3e1d7c7e6c16f61a84b73ed8a2f4466df02",
  ),
  Abi.linuxX64: _gh(
    "linux_amd64.tar.gz",
    "09e70fd99387e52be0194131aafbac111d3404970ccc0a936f77654bba5f691e",
  ),
  Abi.windowsArm64: _gh(
    "windows_arm64.zip",
    "b5c83ab9c836e89ebbe779902495565903b9eddf98688c7bf4af8898693c087e",
  ),
  Abi.windowsX64: _gh(
    "windows_amd64.zip",
    "fbf16c540c4c167fd0b55da15e52cd62ee47a36bdb54e3092583699eff301ef7",
  ),
};

/// uv's release by machine, the static build on Linux.
final uvReleases = <Abi, CliFile>{
  Abi.macosArm64: _uv(
    "aarch64-apple-darwin.tar.gz",
    "12d7e5283a4107716389940d8b7b9eff3e5e8152edf3cf51b26d3a7b6736b4ab",
  ),
  Abi.macosX64: _uv(
    "x86_64-apple-darwin.tar.gz",
    "eb37547e938896bcaa35fb0d7e52b41cb5f62cf4e41f5ea5cc676216e8ef25ff",
  ),
  Abi.linuxArm64: _uv(
    "aarch64-unknown-linux-musl.tar.gz",
    "3dbbf7b37a9d0af4522ac710a56b76217ee99679f4aded4b1ceb6f72ee37d825",
  ),
  Abi.linuxX64: _uv(
    "x86_64-unknown-linux-musl.tar.gz",
    "fc144c577172cbfa374cba6d7c5495007e9d176cc8eea57b028797e8cce817d5",
  ),
  Abi.windowsArm64: _uv(
    "aarch64-pc-windows-msvc.zip",
    "7f95115162af9e345304e9b4e3c7a24e0d0e1601220103b4fbffb7c1dd6adfe9",
  ),
  Abi.windowsX64: _uv(
    "x86_64-pc-windows-msvc.zip",
    "36f0b1614657755db8782842a627bc56f293a6275cfc5d14fa2d62b215646a55",
  ),
};

CliFile _gh(String build, String sha256) => _release(
  "gh",
  "https://github.com/cli/cli/releases/download/v$ghVersion/"
      "gh_${ghVersion}_$build",
  sha256,
);

CliFile _uv(String build, String sha256) => _release(
  "uv",
  "https://github.com/astral-sh/uv/releases/download/$uvVersion/uv-$build",
  sha256,
);

CliFile _release(String name, String url, String sha256) {
  final file = url.contains("windows") ? "$name.exe" : name;
  return CliFile(
    name: file,
    url: Uri.parse(url),
    checksum: CliChecksum.sha256(sha256),
    packing: url.endsWith(".zip")
        ? ZipProgram(member: file)
        : TarGzProgram(member: file),
  );
}
