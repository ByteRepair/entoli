import "dart:io";

import "package:entoli_core/model/media_tools.dart";
import "package:entoli_media/entoli_media.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;

/// The repository root, found by its fixtures: the working directory is the
/// package when run there and the workspace when run from the root.
String? _repoRoot() {
  var dir = Directory.current.absolute.path;
  for (var i = 0; i < 6; i++) {
    if (File(
      p.join(dir, "tool", "media", "fixtures", "one.pdf"),
    ).existsSync()) {
      return dir;
    }
    dir = p.dirname(dir);
  }
  return null;
}

/// The shim `tool/media/build.sh` staged for this host, or null where it has
/// not been built.
String? _hostShim(String root) {
  final targets = switch (Platform.operatingSystem) {
    "macos" => [
      ("macos-arm64", p.join("EntoliMedia.framework", "EntoliMedia")),
    ],
    "linux" => [("linux-x64", "libentoli_media.so")],
    "windows" => [("win-x64", "entoli_media.dll")],
    _ => const <(String, String)>[],
  };
  for (final (target, name) in targets) {
    final path = p.join(root, "build", "media", target, name);
    if (File(path).existsSync()) return path;
  }
  return null;
}

void main() {
  final root = _repoRoot();
  final shim = root == null ? null : _hostShim(root);

  test(
    "the host's built shim answers a real call",
    () async {
      final tools = await NativeTools.openAt(shim!);
      expect(tools, isNotNull);
      final fixture = p.join(root!, "tool", "media", "fixtures", "one.pdf");
      final outcome = await tools!.call(PdfOp.info.op, {
        "path": fixture,
      }).outcome;
      expect(outcome.ok, isTrue, reason: "error: ${outcome.error}");
      expect(outcome.result, isA<Map>());
      expect((outcome.result as Map)["pages"], 1);
      tools.close();
    },
    skip: shim == null
        ? "no build/media shim for this host; run tool/media/build.sh"
        : null,
  );

  test(
    "a build with no shim offers no tools",
    () async {
      expect(await NativeTools.open(), isNull);
    },
    skip: Platform.environment["ENTOLI_MEDIA_LIB"] != null
        ? "ENTOLI_MEDIA_LIB names a shim"
        : null,
  );
}
