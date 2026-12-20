import AppKit

/// The displays, in desktop points: global coordinates with the origin at the
/// top left of the main display, y growing down, as `CGEvent` uses them.
/// AppKit's own are flipped about the main display.
enum Displays {
  static func all() -> [(id: CGDirectDisplayID, frame: CGRect, scale: CGFloat)] {
    NSScreen.screens.compactMap { screen in
      screen.displayID.map { ($0, CGDisplayBounds($0), screen.backingScaleFactor) }
    }
  }

  /// The display [point] is on, or the main one.
  static func under(_ point: CGPoint) -> CGDirectDisplayID {
    all().first { $0.frame.contains(point) }?.id ?? CGMainDisplayID()
  }

  /// The AppKit point of desktop [point].
  static func appKit(_ point: CGPoint) -> NSPoint {
    NSPoint(x: point.x, y: CGDisplayBounds(CGMainDisplayID()).height - point.y)
  }
}

extension NSScreen {
  var displayID: CGDirectDisplayID? {
    (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
      .map { CGDirectDisplayID($0.uint32Value) }
  }
}

extension CGRect {
  var native: NativeRect {
    NativeRect(x: minX, y: minY, width: width, height: height)
  }
}
