import "dart:io";

import "package:entoli_media/src/native_library.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;

void main() {
  String tempRoot() {
    final root = Directory.systemTemp.createTempSync("entoli-media-locate");
    addTearDown(() => root.deleteSync(recursive: true));
    return root.path;
  }

  test("ENTOLI_MEDIA_LIB replaces the platform lookup", () async {
    for (final (value, path) in [
      ("/somewhere/libentoli_media.so", "/somewhere/libentoli_media.so"),
      ("process", null),
    ]) {
      final location = await NativeLibrary.locate(
        environment: {"ENTOLI_MEDIA_LIB": value},
      );
      expect(location, isNotNull, reason: value);
      expect(location?.path, path, reason: value);
    }
  });

  test("a host whose layout has nothing answers null", () async {
    final root = tempRoot();
    final location = await NativeLibrary.locate(
      environment: const {},
      executable: p.join(root, "bin", "entoli"),
    );
    expect(location, isNull);
  });

  test("the host's own layout is found", () async {
    final root = tempRoot();
    String shipped(String relative) {
      final at = p.join(root, relative);
      File(at).parent.createSync(recursive: true);
      File(at).writeAsStringSync("x");
      return at;
    }

    final expected = switch (Platform.operatingSystem) {
      "macos" => shipped(
        p.join("Frameworks", "EntoliMedia.framework", "EntoliMedia"),
      ),
      "linux" => shipped(p.join("lib", "libentoli_media.so")),
      "windows" => shipped(p.join("bin", "entoli_media.dll")),
      _ => null,
    };
    if (expected == null) return;

    final location = await NativeLibrary.locate(
      environment: const {},
      executable: p.join(root, "bin", "entoli"),
    );
    expect(location?.path, expected);
  });
}
