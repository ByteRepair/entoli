import "dart:io";

import "package:entoli_media/src/native_library.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;

void main() {
  test("ENTOLI_MEDIA_LIB replaces the platform lookup", () async {
    final location = await NativeLibrary.locate(
      environment: const {"ENTOLI_MEDIA_LIB": "/somewhere/libentoli_media.so"},
    );
    expect(location?.path, "/somewhere/libentoli_media.so");
  });

  test("ENTOLI_MEDIA_LIB=process means the process itself", () async {
    final location = await NativeLibrary.locate(
      environment: const {"ENTOLI_MEDIA_LIB": "process"},
    );
    expect(location, isNotNull);
    expect(location?.path, isNull);
  });

  test("a host whose layout has nothing answers null", () async {
    final root = Directory.systemTemp.createTempSync("entoli-media-locate");
    addTearDown(() => root.deleteSync(recursive: true));
    final location = await NativeLibrary.locate(
      environment: const {},
      executable: p.join(root.path, "bin", "entoli"),
    );
    expect(location, isNull);
  });

  test("the host's own layout is found", () async {
    final root = Directory.systemTemp.createTempSync("entoli-media-locate");
    addTearDown(() => root.deleteSync(recursive: true));
    String shipped(String relative) {
      final at = p.join(root.path, relative);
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
      executable: p.join(root.path, "bin", "entoli"),
    );
    expect(location?.path, expected);
  });
}
