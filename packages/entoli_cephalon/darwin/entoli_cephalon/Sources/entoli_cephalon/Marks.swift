import AppKit

/// What the model drew for the user: one clear panel over each display,
/// above the apps, out of every capture and every click.
final class Marks {
  private var panels: [CGDirectDisplayID: NSPanel] = [:]

  func show(_ marks: [NativeMark]) {
    for panel in panels.values { panel.orderOut(nil) }
    panels = [:]
    guard !marks.isEmpty else { return }
    for screen in NSScreen.screens {
      guard let id = screen.displayID else { continue }
      let panel = NSPanel(
        contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered, defer: false)
      panel.isOpaque = false
      panel.backgroundColor = .clear
      panel.hasShadow = false
      panel.ignoresMouseEvents = true
      panel.level = .statusBar
      panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
      panel.hidesOnDeactivate = false
      panel.isReleasedWhenClosed = false
      panel.sharingType = .none
      panel.contentView = MarksView(marks: marks, origin: CGDisplayBounds(id).origin)
      panel.setFrame(screen.frame, display: true)
      panel.orderFrontRegardless()
      panels[id] = panel
    }
  }
}

/// The marks as one display shows them: a mark's desktop points less the
/// display's origin are the view's, y down.
private final class MarksView: NSView {
  private let marks: [NativeMark]
  private let origin: CGPoint

  init(marks: [NativeMark], origin: CGPoint) {
    self.marks = marks
    self.origin = origin
    super.init(frame: .zero)
  }

  required init?(coder: NSCoder) { fatalError("not from a nib") }

  override var isFlipped: Bool { true }

  override func draw(_ dirtyRect: NSRect) {
    guard let context = NSGraphicsContext.current?.cgContext else { return }
    for mark in marks { draw(mark, in: context) }
  }

  private func draw(_ mark: NativeMark, in context: CGContext) {
    let points = stride(from: 0, to: mark.points.count - 1, by: 2).map {
      CGPoint(x: mark.points[$0] - origin.x, y: mark.points[$0 + 1] - origin.y)
    }
    let stroke = Self.color(mark.color) ?? .systemRed
    let fill = Self.color(mark.fill)
    let width = mark.width ?? 3
    let path = CGMutablePath()
    switch mark.kind {
    case "background":
      (Self.color(mark.color) ?? .black).withAlphaComponent(0.45).setFill()
      bounds.fill()
      return
    case "label":
      guard let at = points.first, let text = mark.text else { return }
      let size = mark.size ?? 15
      let attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: size, weight: mark.emphasized ? .bold : .medium),
        .foregroundColor: Self.color(mark.color) ?? .white,
      ]
      let string = NSAttributedString(string: text, attributes: attributes)
      let box = CGRect(origin: at, size: string.size()).insetBy(dx: -6, dy: -3)
      (fill ?? NSColor.black.withAlphaComponent(0.7)).setFill()
      NSBezierPath(roundedRect: box, xRadius: 5, yRadius: 5).fill()
      string.draw(at: at)
      return
    case "rect", "platter":
      guard points.count == 2 else { return }
      let rect = CGRect(
        x: min(points[0].x, points[1].x), y: min(points[0].y, points[1].y),
        width: abs(points[1].x - points[0].x), height: abs(points[1].y - points[0].y))
      let radius = mark.radius ?? (mark.kind == "platter" ? 12 : 0)
      path.addRoundedRect(
        in: rect, cornerWidth: min(radius, rect.width / 2),
        cornerHeight: min(radius, rect.height / 2))
    case "circle", "arc":
      guard let centre = points.first, let radius = mark.radius else { return }
      let start = (mark.start ?? 0) * .pi / 180
      let end = (mark.end ?? 360) * .pi / 180
      path.addArc(center: centre, radius: radius, startAngle: start, endAngle: end, clockwise: false)
    default:
      guard points.count >= 2 else { return }
      path.addLines(between: points)
    }
    if let fill {
      context.addPath(path)
      context.setFillColor((mark.kind == "platter" ? fill.withAlphaComponent(0.85) : fill).cgColor)
      context.fillPath()
    }
    if fill == nil || mark.color != nil {
      context.addPath(path)
      context.setStrokeColor(stroke.cgColor)
      context.setLineWidth(width)
      context.setLineCap(.round)
      context.setLineJoin(.round)
      context.strokePath()
    }
  }

  /// A name or #rrggbb.
  static func color(_ name: String?) -> NSColor? {
    guard let name = name?.lowercased() else { return nil }
    if name.hasPrefix("#"), name.count == 7, let value = Int(name.dropFirst(), radix: 16) {
      return NSColor(
        srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
        blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }
    return [
      "red": .systemRed, "green": .systemGreen, "blue": .systemBlue, "yellow": .systemYellow,
      "orange": .systemOrange, "purple": .systemPurple, "pink": .systemPink, "teal": .systemTeal,
      "white": .white, "black": .black, "gray": .systemGray, "grey": .systemGray,
    ][name]
  }
}
