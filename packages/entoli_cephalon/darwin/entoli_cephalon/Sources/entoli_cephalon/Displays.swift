import AppKit

/// The displays, in desktop points: global coordinates with the origin at the
/// top left of the main display, y growing down, as `CGEvent` and the
/// window list use them. AppKit's own are flipped about the main display.
enum Displays {
  static func all() -> [CephalonDisplay] {
    NSScreen.screens.compactMap(describe)
  }

  /// [id], or the main display where [id] is null or gone.
  static func find(_ id: Int64?) -> (CGDirectDisplayID, CephalonDisplay)? {
    let screens = NSScreen.screens.compactMap { screen in
      describe(screen).map { (CGDirectDisplayID($0.id), $0) }
    }
    let wanted = id.flatMap { CGDirectDisplayID(exactly: $0) }
    return screens.first { wanted != nil && $0.0 == wanted }
      ?? screens.first { $0.1.primary }
      ?? screens.first
  }

  static func describe(_ screen: NSScreen) -> CephalonDisplay? {
    guard let id = screen.displayID else { return nil }
    let bounds = CGDisplayBounds(id)
    return CephalonDisplay(
      id: Int64(id), left: bounds.minX, top: bounds.minY, width: bounds.width,
      height: bounds.height, scale: screen.backingScaleFactor, primary: CGDisplayIsMain(id) != 0)
  }

  /// The AppKit point of desktop point ([x], [y]).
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

extension CephalonError {
  static let needsRealPointer = CephalonError(
    code: "needsRealPointer", message: "Only the real pointer would do", details: nil)

  static func denied(_ what: String) -> CephalonError {
    CephalonError(code: "denied", message: "\(what) is not allowed", details: nil)
  }
}
