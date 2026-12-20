import AppKit
import FlutterMacOS
import UniformTypeIdentifiers

/// Turns a captured image into the JPEG sent to Dart, with the ghost cursor
/// drawn where it points.
enum PictureComposer {
  /// [image] as a JPEG, the ghost's arrow drawn at desktop point [ghost].
  static func picture(
    _ image: CGImage, of display: CephalonDisplay, ghost: CGPoint?
  ) -> CephalonPicture? {
    let composed: CGImage? =
      if let ghost { drawn(image, of: display, ghost: ghost) } else { image }
    guard let composed else { return nil }
    let data = NSMutableData()
    guard
      let destination = CGImageDestinationCreateWithData(
        data, UTType.jpeg.identifier as CFString, 1, nil)
    else { return nil }
    CGImageDestinationAddImage(
      destination, composed,
      [kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { return nil }
    return CephalonPicture(
      jpeg: FlutterStandardTypedData(bytes: data as Data), width: Int64(composed.width),
      height: Int64(composed.height), display: display, capturedAtMs: now)
  }

  static var now: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

  /// [image] with the ghost's arrow drawn at desktop point [ghost].
  private static func drawn(
    _ image: CGImage, of display: CephalonDisplay, ghost: CGPoint
  ) -> CGImage? {
    let width = image.width
    let height = image.height
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
      let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: space,
        bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
          | CGBitmapInfo.byteOrder32Little.rawValue)
    else { return nil }
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    let ratio = CGFloat(width) / display.width
    context.translateBy(x: 0, y: CGFloat(height))
    context.scaleBy(x: 1, y: -1)
    let tip = CGPoint(x: (ghost.x - display.left) * ratio, y: (ghost.y - display.top) * ratio)
    GhostArrow.draw(in: context, tip: tip, scale: max(ratio, 1))
    return context.makeImage()
  }
}
