// What both store runs share: the devices each store asks for, and the fonts.
import "dart:convert";
import "dart:io";
import "dart:typed_data";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";

class Device {
  const Device(
    this.name,
    this.pixels,
    this.ratio,
    this.platform, {
    this.top,
    this.bottom,
  });

  final String name;
  final Size pixels;
  final double ratio;
  final TargetPlatform platform;

  /// The system bars, in logical pixels, where they differ from the platform's.
  final double? top;
  final double? bottom;

  String get store => switch (platform) {
    TargetPlatform.android => "play",
    TargetPlatform.iOS || TargetPlatform.macOS => "appstore",
    _ => "desktop",
  };

  /// A phone's and a tablet's screenshot has the bars; a desktop's has none.
  EdgeInsets get bars => EdgeInsets.only(
    top: top ?? (platform == TargetPlatform.android ? 24 : 0),
    bottom: bottom ?? (platform == TargetPlatform.android ? 16 : 0),
  );

  bool get handheld =>
      platform == TargetPlatform.android || platform == TargetPlatform.iOS;
}

const devices = [
  Device("phone", Size(1080, 1920), 2.625, TargetPlatform.android),
  Device("tablet-7", Size(1200, 1920), 2, TargetPlatform.android),
  Device("tablet-10", Size(1600, 2560), 2, TargetPlatform.android),
  Device(
    "iphone-6.9",
    Size(1320, 2868),
    3,
    TargetPlatform.iOS,
    top: 62,
    bottom: 34,
  ),
  Device(
    "iphone-6.3",
    Size(1206, 2622),
    3,
    TargetPlatform.iOS,
    top: 62,
    bottom: 34,
  ),
  Device(
    "ipad-13",
    Size(2064, 2752),
    2,
    TargetPlatform.iOS,
    top: 24,
    bottom: 20,
  ),
  Device("mac", Size(2880, 1800), 2, TargetPlatform.macOS),
  Device("desktop", Size(1920, 1080), 1.5, TargetPlatform.linux),
];

/// The flutter_test binding draws every family as boxes until the real fonts
/// are loaded off the asset manifest.
Future<void> loadFonts() async {
  final manifest =
      jsonDecode(await rootBundle.loadString("FontManifest.json")) as List;
  await Future.wait(
    manifest.cast<Map<String, dynamic>>().map((family) {
      final loader = FontLoader(family["family"] as String);
      for (final font in (family["fonts"] as List).cast<Map>()) {
        loader.addFont(rootBundle.load(font["asset"] as String));
      }
      return loader.load();
    }),
  );
}

/// Writes what [boundary] paints to [path] as a PNG.
Future<void> savePng(
  WidgetTester tester,
  GlobalKey boundary,
  String path, {
  double ratio = 1,
}) async {
  await tester.runAsync(() async {
    final render =
        boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await render.toImage(pixelRatio: ratio);
    final rgba = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final png = _rgbPng(rgba!, image.width, image.height);
    image.dispose();
    File(path)
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(png);
  });
  // ignore: avoid_print
  print("wrote $path");
}

/// A PNG with no alpha channel: both stores refuse a screenshot that has one,
/// and the engine's own encoder always writes it.
Uint8List _rgbPng(ByteData rgba, int width, int height) {
  final rows = BytesBuilder(copy: false);
  for (var y = 0; y < height; y++) {
    final row = Uint8List(1 + width * 3);
    for (var x = 0; x < width; x++) {
      final i = (y * width + x) * 4;
      row[1 + x * 3] = rgba.getUint8(i);
      row[2 + x * 3] = rgba.getUint8(i + 1);
      row[3 + x * 3] = rgba.getUint8(i + 2);
    }
    rows.add(row);
  }
  final header = ByteData(13)
    ..setUint32(0, width)
    ..setUint32(4, height)
    ..setUint8(8, 8)
    ..setUint8(9, 2);
  final out = BytesBuilder(copy: false)
    ..add(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  void chunk(String type, List<int> data) {
    final body = [...ascii.encode(type), ...data];
    out
      ..add((ByteData(4)..setUint32(0, data.length)).buffer.asUint8List())
      ..add(body)
      ..add((ByteData(4)..setUint32(0, _crc32(body))).buffer.asUint8List());
  }

  chunk("IHDR", header.buffer.asUint8List());
  chunk("IDAT", zlib.encode(rows.takeBytes()));
  chunk("IEND", const []);
  return out.takeBytes();
}

int _crc32(List<int> bytes) {
  var crc = 0xFFFFFFFF;
  for (final b in bytes) {
    crc ^= b;
    for (var k = 0; k < 8; k++) {
      crc = crc & 1 != 0 ? 0xEDB88320 ^ (crc >> 1) : crc >> 1;
    }
  }
  return crc ^ 0xFFFFFFFF;
}
