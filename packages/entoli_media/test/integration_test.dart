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
    "the host's built shim answers the three libraries' calls",
    () async {
      final tools = (await NativeTools.openAt(shim!))!;
      String fixture(String name) =>
          p.join(root!, "tool", "media", "fixtures", name);
      Future<Map<String, Object?>> result(
        String op,
        Map<String, Object?> args,
      ) async {
        final outcome = await tools.call(op, args).outcome;
        expect(outcome.ok, isTrue, reason: "$op: ${outcome.error}");
        expect(outcome.result, isA<Map>(), reason: op);
        return (outcome.result as Map).cast<String, Object?>();
      }

      final info = await result(PdfOp.info.op, {"path": fixture("one.pdf")});
      expect(info["pages"], 1);
      final text = await result(PdfOp.extractText.op, {
        "path": fixture("one.pdf"),
      });
      expect(text["text"], contains("Hello Media"));

      final probe = await result(MediaOp.probe.op, {
        "path": fixture("tone.wav"),
      });
      expect(probe["duration"], isNotNull);

      final identify = await result(ImageOp.identify.op, {
        "path": fixture("dots.png"),
      });
      expect(identify["width"], 32);

      final dir = Directory.systemTemp.createTempSync("entoli-media-test");
      addTearDown(() => dir.deleteSync(recursive: true));
      final resized = p.join(dir.path, "small.png");
      final outcome = await result(ImageOp.resize.op, {
        "path": fixture("dots.png"),
        "output": resized,
        "width": 16,
      });
      expect(outcome["files"], contains(resized));
      expect(File(resized).lengthSync(), greaterThan(0));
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
