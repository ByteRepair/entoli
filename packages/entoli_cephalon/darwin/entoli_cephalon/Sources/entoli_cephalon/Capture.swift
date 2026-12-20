import AppKit
import FlutterMacOS
import ScreenCaptureKit
import UniformTypeIdentifiers

/// One picture of the desktop through ScreenCaptureKit, Entoli's own windows
/// left out: the active display large at the top left, a thumbnail of each
/// other display beside it, the mouse's outlined in red, and the model's
/// cursor drawn in where the pointer is.
enum Capture {
  /// A thumbnail's share of the large view's width.
  private static let thumbnailShare: CGFloat = 0.2
  private static let gap: CGFloat = 8

  static func picture(
    active: CGDirectDisplayID, width: Int, ghost: CGPoint?, degrees: CGFloat,
    completion: @escaping (Result<NativePicture, Error>) -> Void
  ) {
    guard CGPreflightScreenCaptureAccess() else {
      return completion(.failure(Failures.denied("Screen Recording")))
    }
    Task {
      do {
        let picture = try await compose(
          active: active, width: width, ghost: ghost, degrees: degrees)
        await MainActor.run { completion(.success(picture)) }
      } catch {
        await MainActor.run { completion(.failure(error)) }
      }
    }
  }

  private static func compose(
    active: CGDirectDisplayID, width: Int, ghost: CGPoint?, degrees: CGFloat
  ) async throws -> NativePicture {
    let content = try await SCShareableContent.excludingDesktopWindows(
      false, onScreenWindowsOnly: true)
    let pid = ProcessInfo.processInfo.processIdentifier
    let own = content.applications.filter { $0.processID == pid }
    let displays = content.displays.sorted { a, b in
      a.displayID == active ? true : b.displayID == active ? false : a.displayID < b.displayID
    }
    guard let first = displays.first, first.displayID == active || displays.count == 1 else {
      throw Failures.captureFailed
    }
    let large = CGFloat(width)
    let small = (large * thumbnailShare).rounded()
    var images: [(display: SCDisplay, image: CGImage, frame: CGRect)] = []
    for (index, display) in displays.enumerated() {
      let frame = CGDisplayBounds(display.displayID)
      let pixels = index == 0 ? large : small
      let configuration = SCStreamConfiguration()
      configuration.width = Int(pixels)
      configuration.height = Int((pixels * frame.height / frame.width).rounded())
      // The model sees its blue cursor, drawn below, not the system's.
      configuration.showsCursor = false
      let filter = SCContentFilter(
        display: display, excludingApplications: own, exceptingWindows: [])
      let image = try await SCScreenshotManager.captureImage(
        contentFilter: filter, configuration: configuration)
      images.append((display, image, frame))
    }

    // Laid out top-down: the large view, then the thumbnails in a column.
    var views: [NativeView] = []
    var y: CGFloat = 0
    for (index, shot) in images.enumerated() {
      let w = CGFloat(shot.image.width)
      let h = CGFloat(shot.image.height)
      let rect =
        index == 0
        ? CGRect(x: 0, y: 0, width: w, height: h)
        : CGRect(x: large + gap, y: y, width: w, height: h)
      if index > 0 { y += h + gap }
      views.append(
        NativeView(
          display: Int64(shot.display.displayID), pixels: rect.native, frame: shot.frame.native))
    }
    let totalWidth = images.count > 1 ? large + gap + small : large
    let totalHeight = max(CGFloat(images[0].image.height), y - gap)
    let pointer = CGEvent(source: nil)?.location ?? .zero
    let mouse = Displays.under(pointer)

    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
      let context = CGContext(
        data: nil, width: Int(totalWidth), height: Int(totalHeight), bitsPerComponent: 8,
        bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
          | CGBitmapInfo.byteOrder32Little.rawValue)
    else { throw Failures.captureFailed }
    context.setFillColor(CGColor(gray: 0.5, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: totalWidth, height: totalHeight))
    // y down from here, as the views are laid out.
    context.translateBy(x: 0, y: totalHeight)
    context.scaleBy(x: 1, y: -1)
    for (shot, view) in zip(images, views) {
      let rect = CGRect(
        x: view.pixels.x, y: view.pixels.y, width: view.pixels.width,
        height: view.pixels.height)
      context.saveGState()
      // An image drawn into a flipped context comes out upside down.
      context.translateBy(x: rect.minX, y: rect.maxY)
      context.scaleBy(x: 1, y: -1)
      context.draw(shot.image, in: CGRect(origin: .zero, size: rect.size))
      context.restoreGState()
      if shot.display.displayID == mouse, view.display != views[0].display {
        context.setStrokeColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.setLineWidth(3)
        context.stroke(rect.insetBy(dx: 1.5, dy: 1.5))
      }
    }
    if let ghost, images[0].frame.contains(ghost) {
      let frame = images[0].frame
      let ratio = large / frame.width
      GhostArrow.draw(
        in: context,
        tip: CGPoint(x: (ghost.x - frame.minX) * ratio, y: (ghost.y - frame.minY) * ratio),
        scale: max(ratio, 1), degrees: degrees)
    }
    guard let composed = context.makeImage() else { throw Failures.captureFailed }
    let data = NSMutableData()
    guard
      let destination = CGImageDestinationCreateWithData(
        data, UTType.jpeg.identifier as CFString, 1, nil)
    else { throw Failures.captureFailed }
    CGImageDestinationAddImage(
      destination, composed, [kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { throw Failures.captureFailed }
    return NativePicture(
      jpeg: FlutterStandardTypedData(bytes: data as Data), width: Int64(totalWidth),
      height: Int64(totalHeight), views: views, mouseDisplay: Int64(mouse))
  }
}
