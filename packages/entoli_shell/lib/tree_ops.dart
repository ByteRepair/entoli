import "dart:io";

import "file_modes.dart" show setTreeWritable;

/// Whole-tree operations on a rootfs, shelled out because proot leaves
/// mode-0000 bind stubs behind that Dart cannot list.

/// Deletes [path] and everything under it: `chmod -R u+rwX` first, then
/// `rm -rf`, since a mode-0000 stub or anything a guest `chmod`'d read-only
/// can be neither listed nor deleted without it. Null on success, an error
/// message on failure.
Future<String?> removeTree(String path) async {
  final dir = Directory(path);
  if (!dir.existsSync()) return null;
  // The `chmod` below is a process, which iOS refuses, and Windows' read-only
  // attribute is not a mode at all: there libc's chmod and the attributes
  // unlock the tree instead.
  if (Platform.isIOS || Platform.isWindows) {
    try {
      await setTreeWritable([path], writable: true);
    } catch (_) {}
  }
  try {
    await Process.run("chmod", ["-R", "u+rwX", path]);
  } catch (_) {}
  try {
    final rm = await Process.run("rm", ["-rf", path]);
    if (rm.exitCode != 0) return "${rm.stderr}".trim();
    return null;
  } on ProcessException {
    try {
      await dir.delete(recursive: true);
      return null;
    } catch (e) {
      return e.toString();
    }
  }
}

/// Android's `tar` is toybox's; the absolute path is the fallback for a device
/// whose `PATH` does not name it.
Future<ProcessResult> runTar(List<String> args) async {
  for (final t in const ["tar", "/system/bin/tar"]) {
    try {
      return await Process.run(t, args);
    } on ProcessException {
      continue;
    }
  }
  throw const ProcessException("tar", [], "This device has no tar.");
}
