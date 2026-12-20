import AppKit
import FlutterMacOS

/// Cephalon's macOS half: the desktop seen through ScreenCaptureKit, driven
/// with Core Graphics events, the user heard through an event tap, and the
/// window made the bar. One instance, the plugin's.
public final class EntoliCephalonPlugin: NSObject, FlutterPlugin, NativeDesktop {
  private let events: NativeDesktopEvents
  private let ghost = Ghost()
  private lazy var input = Input(ghost: ghost)
  private lazy var watcher = Watcher(ghost: ghost) { [weak self] scope, key in
    self?.events.touched(scope: scope, key: key) { _ in }
  }
  private let accessibility = Accessibility()
  private let marks = Marks()
  private let bar: Bar
  private lazy var hotkey = Hotkey { [weak self] in self?.events.shortcut { _ in } }

  init(registrar: FlutterPluginRegistrar) {
    events = NativeDesktopEvents(binaryMessenger: registrar.messenger)
    bar = Bar(registrar: registrar)
  }

  public static func register(with registrar: FlutterPluginRegistrar) {
    NativeDesktopSetup.setUp(
      binaryMessenger: registrar.messenger, api: EntoliCephalonPlugin(registrar: registrar))
  }

  func displays() throws -> [NativeDisplay] {
    Displays.all().map { NativeDisplay(id: Int64($0.id), frame: $0.frame.native) }
  }

  func capture(
    active: Int64, width: Int64, completion: @escaping (Result<NativePicture, Error>) -> Void
  ) {
    Capture.picture(
      active: CGDirectDisplayID(truncatingIfNeeded: active), width: Int(width),
      ghost: ghost.position == nil ? nil : input.location, degrees: ghost.degrees,
      completion: completion)
  }

  func pointer() throws -> [Double] {
    let at = input.location
    return [at.x, at.y]
  }

  func glide(
    x: Double, y: Double, milliseconds: Int64,
    completion: @escaping (Result<Void, Error>) -> Void
  ) {
    try? checkTrusted()
    input.glide(to: CGPoint(x: x, y: y), milliseconds: milliseconds) {
      completion(.success(()))
    }
  }

  func button(button: NativeButton, down: Bool) throws {
    try checkTrusted()
    input.button(button, down: down)
  }

  func scroll(dy: Int64, dx: Int64) throws {
    try checkTrusted()
    input.scroll(dy: dy, dx: dx)
  }

  func key(chord: String, down: Bool) throws {
    try checkTrusted()
    guard let parsed = KeyChord(chord) else { throw Failures.invalid("no key \(chord)") }
    input.key(parsed, down: down)
  }

  func type(text: String, completion: @escaping (Result<Void, Error>) -> Void) {
    input.type(text) { completion(.success(())) }
  }

  func releaseAll() throws { input.releaseAll() }

  func showCursor(shown: Bool) throws {
    shown ? ghost.show(at: input.location) : ghost.hide()
  }

  func pointCursor(degrees: Double) throws { ghost.point(degrees) }

  func mark(marks: [NativeMark]) throws { self.marks.show(marks) }

  func watch(on: Bool) throws {
    on ? watcher.start() : watcher.stop()
  }

  func confirming(on: Bool) throws { watcher.confirming = on }

  func focus() throws -> NativeFocus { accessibility.focus() }

  func elementAt(x: Double, y: Double) throws -> String? {
    accessibility.describe(at: CGPoint(x: x, y: y))
  }

  func permissions() throws -> NativePermissions { Permissions.current() }

  func request(permission: NativePermission) throws { Permissions.request(permission) }

  func enterBar(height: Double) throws { try bar.enter(height: height) }

  func leaveBar() throws { bar.leave() }

  func registerShortcut(chord: String) throws { try hotkey.register(chord) }

  func unregisterShortcut() throws { hotkey.unregister() }

  private func checkTrusted() throws {
    guard AXIsProcessTrusted() else { throw Failures.denied("Accessibility") }
  }
}
