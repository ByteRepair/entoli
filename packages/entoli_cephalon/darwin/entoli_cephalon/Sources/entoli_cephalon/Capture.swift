import AppKit
import FlutterMacOS
import ScreenCaptureKit
import UniformTypeIdentifiers
import VideoToolbox

/// Pictures of a display through ScreenCaptureKit, with every window of
/// Entoli's own left out and the ghost cursor drawn in where it points.
final class Capture: NSObject, SCStreamOutput, SCStreamDelegate {
  private struct Target {
    let filter: SCContentFilter
    let display: CephalonDisplay
  }

  private let ghost: Ghost
  private let frames: CephalonFlutterApi
  private let queue = DispatchQueue(label: "entoli.cephalon.frames")
  private var stream: SCStream?
  private var timer: DispatchSourceTimer?
  /// Bumped by every start and stop, so a start whose content arrives after
  /// a stop does nothing.
  private var generation = 0
  /// The stream's newest picture, on [queue] only.
  private var latest: CGImage?

  init(ghost: Ghost, frames: CephalonFlutterApi) {
    self.ghost = ghost
    self.frames = frames
  }

  func still(
    display: Int64?, maxWidth: Int64?,
    completion: @escaping (Result<CephalonPicture, Error>) -> Void
  ) {
    let ghost = self.ghost
    let found: (CGDirectDisplayID, CephalonDisplay)
    do { found = try Self.checked(display) } catch { return completion(.failure(error)) }
    target(found) { result in
      switch result {
      case .failure(let error): completion(.failure(error))
      case .success(let target):
        SCScreenshotManager.captureImage(
          contentFilter: target.filter,
          configuration: Self.configuration(target.display, maxWidth)
        ) { image, error in
          let picture = image.flatMap {
            Self.picture($0, of: target.display, ghost: ghost.position)
          }
          DispatchQueue.main.async {
            if let picture {
              completion(.success(picture))
            } else {
              completion(.failure(error ?? Self.failed))
            }
          }
        }
      }
    }
  }

  /// Sends a picture through [CephalonFlutterApi.frame] [fps] times a second
  /// until [stop]: the stream's newest, with the ghost where it is now. A
  /// still screen streams no new frames, and the ghost moving over it must
  /// still be seen. A failure after this returns stops the frames and is
  /// reported through [CephalonFlutterApi.frameError].
  func start(display: Int64?, maxWidth: Int64?, fps: Double) throws {
    let found = try Self.checked(display)
    stop()
    let mine = generation
    let interval = 1 / min(max(fps, 0.1), 30)
    target(found) { [weak self] result in
      guard let self, self.generation == mine else { return }
      switch result {
      case .failure(let error): self.fail(mine, error)
      case .success(let target): self.stream(target, maxWidth: maxWidth, interval: interval)
      }
    }
  }

  /// Stops the frames of start [mine], if they are still the current ones,
  /// so no stale picture goes on being sent.
  private func fail(_ mine: Int, _ error: Error) {
    guard generation == mine else { return }
    stop()
    let frames = self.frames
    let message = error.localizedDescription
    DispatchQueue.main.async { frames.frameError(message: message) { _ in } }
  }

  func stop() {
    generation += 1
    timer?.cancel()
    timer = nil
    stream?.stopCapture(completionHandler: nil)
    stream = nil
    queue.async { self.latest = nil }
  }

  private func stream(_ target: Target, maxWidth: Int64?, interval: Double) {
    let configuration = Self.configuration(target.display, maxWidth)
    configuration.minimumFrameInterval = CMTime(seconds: interval, preferredTimescale: 600)
    configuration.pixelFormat = kCVPixelFormatType_32BGRA
    configuration.queueDepth = 3
    let stream = SCStream(filter: target.filter, configuration: configuration, delegate: self)
    let mine = generation
    do {
      try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
    } catch {
      fail(mine, error)
      return
    }
    stream.startCapture { [weak self] error in
      guard let error else { return }
      DispatchQueue.main.async { self?.fail(mine, error) }
    }
    self.stream = stream

    let timer = DispatchSource.makeTimerSource(queue: queue)
    let ghost = self.ghost
    let frames = self.frames
    // The last picture sent, on [queue]: a still screen under a still ghost
    // needs no new JPEG.
    var sent: (image: CGImage, ghost: CGPoint?, picture: CephalonPicture)?
    timer.schedule(deadline: .now() + interval, repeating: interval)
    timer.setEventHandler { [weak self] in
      guard let image = self?.latest else { return }
      let at = ghost.position
      let picture: CephalonPicture
      if let sent, sent.image === image, sent.ghost == at {
        var again = sent.picture
        again.capturedAtMs = Self.now
        picture = again
      } else {
        guard let fresh = Self.picture(image, of: target.display, ghost: at) else { return }
        picture = fresh
      }
      sent = (image, at, picture)
      DispatchQueue.main.async { frames.frame(picture: picture) { _ in } }
    }
    timer.resume()
    self.timer = timer
  }

  func stream(
    _ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
    of type: SCStreamOutputType
  ) {
    guard type == .screen, sampleBuffer.isValid,
      let attachments = CMSampleBufferGetSampleAttachmentsArray(
        sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
      let status = attachments.first?[.status] as? Int,
      SCFrameStatus(rawValue: status) == .complete,
      let buffer = sampleBuffer.imageBuffer
    else { return }
    var image: CGImage?
    VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &image)
    if let image { latest = image }
  }

  func stream(_ stream: SCStream, didStopWithError error: Error) {
    DispatchQueue.main.async { [weak self] in
      guard let self, stream === self.stream else { return }
      self.fail(self.generation, error)
    }
  }

  private static let failed = CephalonError(
    code: "capture", message: "The display could not be captured", details: nil)

  /// [display], once screen recording is allowed.
  private static func checked(_ display: Int64?) throws -> (CGDirectDisplayID, CephalonDisplay) {
    guard CGPreflightScreenCaptureAccess() else { throw CephalonError.denied("Screen recording") }
    guard let found = Displays.find(display) else { throw failed }
    return found
  }

  /// The filter for display [found] that leaves out this app, by process and
  /// by bundle identifier.
  private func target(
    _ found: (CGDirectDisplayID, CephalonDisplay),
    _ done: @escaping (Result<Target, Error>) -> Void
  ) {
    let (id, described) = found
    let pid = ProcessInfo.processInfo.processIdentifier
    let bundle = Bundle.main.bundleIdentifier
    SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) {
      content, error in
      let screen = content?.displays.first { $0.displayID == id }
      let own = (content?.applications ?? []).filter {
        $0.processID == pid || (bundle != nil && $0.bundleIdentifier == bundle)
      }
      DispatchQueue.main.async {
        guard let screen else {
          done(.failure(error ?? Self.failed))
          return
        }
        let filter = SCContentFilter(display: screen, excludingApplications: own, exceptingWindows: [])
        done(.success(Target(filter: filter, display: described)))
      }
    }
  }

  /// No wider than [maxWidth] pixels, nor than the display's own.
  private static func configuration(
    _ display: CephalonDisplay, _ maxWidth: Int64?
  ) -> SCStreamConfiguration {
    let configuration = SCStreamConfiguration()
    let full = display.width * display.scale
    let width = maxWidth.map { min(full, Double(max($0, 1))) } ?? full
    configuration.width = Int(width.rounded())
    configuration.height = Int((width * display.height / display.width).rounded())
    // The model sees the ghost, not the user's pointer.
    configuration.showsCursor = false
    return configuration
  }

  /// [image] as a JPEG, the ghost's arrow drawn at desktop point [ghost].
  private static func picture(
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

  private static var now: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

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
