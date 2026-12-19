import "dart:typed_data";

import "package:entoli_core/model/cephalon/desktop_host.dart";
import "package:flutter_test/flutter_test.dart";

DesktopPicture _picture({
  required DesktopRect bounds,
  required int width,
  required int height,
}) => DesktopPicture(
  jpeg: Uint8List(0),
  width: width,
  height: height,
  display: DesktopDisplay(id: 1, bounds: bounds, scale: 2),
  capturedAt: DateTime(2026),
);

void main() {
  test("a picture at the display's pixel size maps to half the points", () {
    final picture = _picture(
      bounds: const DesktopRect(0, 0, 1440, 900),
      width: 2880,
      height: 1800,
    );
    expect(picture.toDesktop(2880, 1800), (x: 1440.0, y: 900.0));
    expect(picture.toDesktop(100, 50), (x: 50.0, y: 25.0));
  });

  test("a second display's offset is added", () {
    final picture = _picture(
      bounds: const DesktopRect(-1920, 120, 1920, 1080),
      width: 1280,
      height: 720,
    );
    expect(picture.toDesktop(0, 0), (x: -1920.0, y: 120.0));
    expect(picture.toDesktop(640, 360), (x: -960.0, y: 660.0));
  });
}
