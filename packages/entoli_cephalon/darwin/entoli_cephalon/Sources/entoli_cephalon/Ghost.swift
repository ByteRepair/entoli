import AppKit

/// The ghost cursor's arrow, drawn into the panel and into every picture
/// (the panel being left out of capture, as all of Entoli's windows are).
enum GhostArrow {
  /// The outline in points, tip at the origin, y down.
  private static let outline: [CGPoint] = [
    CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 22), CGPoint(x: 5.5, y: 17),
    CGPoint(x: 9.5, y: 26), CGPoint(x: 13, y: 24.5), CGPoint(x: 9, y: 16),
    CGPoint(x: 16, y: 16),
  ]

  static let size = CGSize(width: 16, height: 26)
  private static let border = CGColor(srgbRed: 0.043, green: 0.106, blue: 0.227, alpha: 0.9)
  private static let fill = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.82)

  /// Draws the arrow with its tip at [tip], [scale] times its size, into a
  /// context whose y grows down.
  static func draw(in context: CGContext, tip: CGPoint, scale: CGFloat) {
    let path = CGMutablePath()
    path.addLines(between: outline)
    path.closeSubpath()
    context.saveGState()
    context.translateBy(x: tip.x, y: tip.y)
    context.scaleBy(x: scale, y: scale)
    context.setShadow(
      offset: CGSize(width: 0, height: 1.5), blur: 4,
      color: CGColor(gray: 0, alpha: 0.35))
    context.addPath(path)
    context.setFillColor(fill)
    context.fillPath()
    context.setShadow(offset: .zero, blur: 0, color: nil)
    context.addPath(path)
    context.setStrokeColor(border)
    context.setLineWidth(1.6)
    context.setLineJoin(.round)
    context.strokePath()
    context.restoreGState()
  }
}

/// The ghost cursor's window: over everything on every space, never
/// clickable, never activating the app.
final class Ghost {
  /// Room around the arrow for its shadow.
  private static let margin: CGFloat = 8

  private var panel: NSPanel?
  private let lock = NSLock()
  private var shown: CGPoint?
  private var at = CGPoint(x: 0, y: 0)

  /// The arrow's target, in desktop points, while shown: mid-animation this
  /// is where it is headed, matching the ghost cursor's logical position.
  /// Read from capture's queue.
  var position: CGPoint? {
    lock.lock()
    defer { lock.unlock() }
    return shown
  }

  func show() {
    let panel = self.panel ?? makePanel()
    self.panel = panel
    panel.setFrame(frame(at), display: true)
    panel.orderFrontRegardless()
    setShown(at)
  }

  func move(to point: CGPoint, over seconds: Double) {
    at = point
    if position != nil { setShown(point) }
    guard let panel else { return }
    let target = frame(point)
    if seconds <= 0 {
      panel.setFrame(target, display: true)
      return
    }
    NSAnimationContext.runAnimationGroup { context in
      context.duration = seconds
      context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
      panel.animator().setFrame(target, display: true)
    }
  }

  func hide() {
    panel?.orderOut(nil)
    setShown(nil)
  }

  private func setShown(_ point: CGPoint?) {
    lock.lock()
    shown = point
    lock.unlock()
  }

  /// The panel's frame with the arrow's tip at desktop point [tip].
  private func frame(_ tip: CGPoint) -> NSRect {
    let margin = Self.margin
    let size = NSSize(
      width: GhostArrow.size.width + 2 * margin, height: GhostArrow.size.height + 2 * margin)
    let top = Displays.appKit(tip)
    return NSRect(
      x: top.x - margin, y: top.y + margin - size.height, width: size.width,
      height: size.height)
  }

  private func makePanel() -> NSPanel {
    let panel = NSPanel(
      contentRect: frame(at), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
      defer: false)
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.ignoresMouseEvents = true
    panel.level = .screenSaver
    panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.sharingType = .none
    panel.contentView = GhostView(margin: Self.margin)
    return panel
  }
}

private final class GhostView: NSView {
  private let margin: CGFloat

  init(margin: CGFloat) {
    self.margin = margin
    super.init(frame: .zero)
  }

  required init?(coder: NSCoder) { fatalError("not from a nib") }

  override var isFlipped: Bool { true }

  override func draw(_ dirtyRect: NSRect) {
    guard let context = NSGraphicsContext.current?.cgContext else { return }
    GhostArrow.draw(in: context, tip: CGPoint(x: margin, y: margin), scale: 1)
  }
}
