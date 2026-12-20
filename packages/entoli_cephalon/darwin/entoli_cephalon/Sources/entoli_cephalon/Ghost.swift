import AppKit

/// The model's cursor: a blue arrow, drawn in a panel over everything and
/// into every picture (the panel being left out of capture, as all of
/// Entoli's windows are).
enum GhostArrow {
  /// The outline in points, tip at the origin, y down.
  private static let outline: [CGPoint] = [
    CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 22), CGPoint(x: 5.5, y: 17),
    CGPoint(x: 9.5, y: 26), CGPoint(x: 13, y: 24.5), CGPoint(x: 9, y: 16),
    CGPoint(x: 16, y: 16),
  ]

  static let size = CGSize(width: 16, height: 26)
  private static let fill = CGColor(srgbRed: 0.10, green: 0.45, blue: 1, alpha: 0.95)
  private static let border = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.95)

  /// Draws the arrow with its tip at [tip], [scale] times its size, turned
  /// [degrees] clockwise, into a context whose y grows down.
  static func draw(in context: CGContext, tip: CGPoint, scale: CGFloat, degrees: CGFloat = 0) {
    let path = CGMutablePath()
    path.addLines(between: outline)
    path.closeSubpath()
    context.saveGState()
    context.translateBy(x: tip.x, y: tip.y)
    context.rotate(by: degrees * .pi / 180)
    context.scaleBy(x: scale, y: scale)
    context.setShadow(
      offset: CGSize(width: 0, height: 1.5), blur: 4, color: CGColor(gray: 0, alpha: 0.35))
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

/// The arrow's window: over everything on every space, never clickable,
/// never activating the app. It stands where the pointer is.
final class Ghost {
  /// The panel's half-width: the arrow turns about its tip, at the centre.
  private static let reach: CGFloat = 40

  private var panel: NSPanel?

  /// Where it points, in desktop points, while shown.
  private(set) var position: CGPoint?

  /// Degrees clockwise from its usual angle.
  private(set) var degrees: CGFloat = 0

  func point(_ degrees: CGFloat) {
    self.degrees = degrees
    (panel?.contentView as? GhostView)?.degrees = degrees
  }

  func show(at point: CGPoint) {
    let panel = self.panel ?? makePanel()
    self.panel = panel
    position = point
    panel.setFrame(frame(point), display: true)
    panel.orderFrontRegardless()
  }

  func move(to point: CGPoint, over seconds: Double) {
    guard position != nil, let panel else { return }
    position = point
    let target = frame(point)
    if seconds <= 0 { return panel.setFrame(target, display: true) }
    NSAnimationContext.runAnimationGroup { context in
      context.duration = seconds
      context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
      panel.animator().setFrame(target, display: true)
    }
  }

  func hide() {
    panel?.orderOut(nil)
    position = nil
  }

  /// The panel's frame with the arrow's tip at desktop point [tip].
  private func frame(_ tip: CGPoint) -> NSRect {
    let at = Displays.appKit(tip)
    let reach = Self.reach
    return NSRect(x: at.x - reach, y: at.y - reach, width: 2 * reach, height: 2 * reach)
  }

  private func makePanel() -> NSPanel {
    let panel = NSPanel(
      contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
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
    let view = GhostView(reach: Self.reach)
    view.degrees = degrees
    panel.contentView = view
    return panel
  }
}

private final class GhostView: NSView {
  private let reach: CGFloat
  var degrees: CGFloat = 0 {
    didSet { needsDisplay = true }
  }

  init(reach: CGFloat) {
    self.reach = reach
    super.init(frame: .zero)
  }

  required init?(coder: NSCoder) { fatalError("not from a nib") }

  override var isFlipped: Bool { true }

  override func draw(_ dirtyRect: NSRect) {
    guard let context = NSGraphicsContext.current?.cgContext else { return }
    GhostArrow.draw(
      in: context, tip: CGPoint(x: reach, y: reach), scale: 1, degrees: degrees)
  }
}
