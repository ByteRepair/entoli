// What both store runs share: the devices each store asks for, and the fonts.
import "dart:convert";
import "dart:io";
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
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    File(path)
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(bytes!.buffer.asUint8List());
  });
  // ignore: avoid_print
  print("wrote $path");
}
