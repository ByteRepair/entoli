import "dart:async";
import "dart:io";
import "dart:isolate";

import "package:ffi/ffi.dart";
import "package:path/path.dart" as p;
import "package:entoli_core/model/confinement.dart";
import "package:entoli_core/model/download.dart";
import "package:entoli_core/model/read_only_dirs.dart";
import "package:entoli_core/model/rootfs_store.dart";

import "bundled_tools.dart";
import "file_modes.dart";
import "file_rootfs_store.dart";
import "ish_ffi.dart";
import "local_shell.dart";
import "shell_driver.dart";
import "tree_ops.dart";

export "bundled_tools.dart" show BundledTools;
export "cli_guest.dart";
export "file_modes.dart" show makeExecutable;
export "local_shell.dart" show LocalShell, environmentWithoutAppImage;
export "sandbox_grants.dart" show MachineSandboxFolders;
export "shell_driver.dart";
export "terminal_environment.dart";
export "tree_ops.dart" show removeTree;

/// The device's ABI, which only Android answers: what proot runs, and which
/// image of a distribution it downloads.
Future<String?> deviceAbi() =>
    Platform.isIOS ? Future.value(null) : BundledTools.abi();

/// What keeps the host shell's commands in. Linux's is the Landlock helper
/// [HostTerminal] is built with, macOS's the Seatbelt one; a phone's is the
/// OS's own app sandbox.
Confinement hostConfinement() => Platform.isLinux
    ? Confinement.landlock
    : Platform.isMacOS
    ? Confinement.seatbelt
    : Platform.isAndroid || Platform.isIOS
    ? Confinement.appSandbox
    : Confinement.none;

/// The downloaded Linuxes, under `<cacheDir>/rootfs`, fetched by [download].
/// On iOS the unpack is iSH's fakefsify, not the system tar, which the exec
/// ban denies.
RootfsStore openRootfsStore(String cacheDir, StartDownload download) =>
    Platform.isIOS
    ? FileRootfsStore(
        p.join(cacheDir, "rootfs"),
        download: download,
        tar: _ishFakefsify,
      )
    : FileRootfsStore(p.join(cacheDir, "rootfs"), download: download);

/// Where the tools an emulated guest hands the host live: `HostTools`.
String hostToolsDirIn(String cacheDir) => p.join(cacheDir, "host-tools");

/// Lays out the tools this build ships for the device's ABI (Android only),
/// under the cache dir: rebuilt from the APK on demand, so a backup must not
/// carry its symlinks.
Future<Toolset?> installBundledTools(String cacheDir) async {
  if (!Platform.isAndroid) return null;
  final libDir = await BundledTools.nativeLibraryDir();
  if (libDir == null) return null;
  return BundledTools.install(root: p.join(cacheDir, "tools"), libDir: libDir);
}

/// The user's login shell's PATH, or null to keep the inherited one. Only
/// bash and zsh are asked, their profile syntax being known; a profile that
/// prints anything else is why the last non-empty line is read.
Future<String?> captureLoginPath() async {
  final home = LocalShell.machineHomeDir();
  final login = Platform.environment["SHELL"];
  if (home == null || login == null) return null;
  if (!(login.endsWith("/bash") || login == "bash" || login.endsWith("/zsh"))) {
    return null;
  }
  if (!File(login).existsSync()) return null;
  try {
    final process = await Process.start(
      login,
      ["-l", "-c", r'echo "$PATH"'],
      environment: {"HOME": home, "PATH": "/usr/bin:/bin"},
      includeParentEnvironment: false,
    );
    final stdout = process.stdout.transform(systemEncoding.decoder).join();
    unawaited(process.stderr.drain<void>());
    final int code;
    try {
      code = await process.exitCode.timeout(const Duration(seconds: 5));
    } on TimeoutException {
      // A profile that waits on input would otherwise be left running.
      process.kill(ProcessSignal.sigkill);
      return null;
    }
    if (code != 0) return null;
    final lines = (await stdout)
        .split("\n")
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    if (lines.isEmpty) return null;
    final path = lines.last;
    return path.contains("/") ? path : null;
  } on Exception {
    return null;
  }
}

/// iOS's rootfs unpack: iSH's `fakefsify` in-process (iOS denies a child
/// process for `tar`). The FFI call blocks, so it runs on its own isolate.
Future<ProcessResult> _ishFakefsify(String archive, String into) =>
    Isolate.run(() {
      final fn = ishFakefsifyFn;
      if (fn == null) {
        return ProcessResult(
          1,
          1,
          "",
          "iSH fakefsify is not linked into this build.",
        );
      }
      final archivePtr = archive.toNativeUtf8();
      final intoPtr = into.toNativeUtf8();
      try {
        final rc = fn(archivePtr, intoPtr);
        return rc == 0
            ? ProcessResult(0, 0, "", "")
            : ProcessResult(1, rc, "", "fakefsify failed (errno $rc)");
      } finally {
        malloc.free(archivePtr);
        malloc.free(intoPtr);
      }
    });

/// The app's read-only directories, one manager per path. See
/// `model/read_only_dirs.dart` in the core.
final readOnlyDirs = ReadOnlyDirs(setTreeWritable);

/// Deletes a tree that may hold proot's mode-0000 bind stubs, which a plain
/// recursive delete cannot list. The restore clear needs it: the stubs sit
/// deep inside `projects/<project>/rootfs/`.
Future<void> deleteTree(String path) async {
  final err = await removeTree(path);
  if (err != null) throw Exception("could not delete $path: $err");
}
