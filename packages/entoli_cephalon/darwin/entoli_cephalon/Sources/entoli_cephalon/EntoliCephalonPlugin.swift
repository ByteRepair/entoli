import FlutterMacOS
import Foundation

public final class EntoliCephalonPlugin: NSObject, FlutterPlugin {
  /// Held for the life of the process: the hot key and the frame stream
  /// call back into it.
  private static var cephalon: MacCephalon?

  public static func register(with registrar: FlutterPluginRegistrar) {
    let cephalon = MacCephalon(registrar: registrar)
    CephalonHostApiSetup.setUp(binaryMessenger: registrar.messenger, api: cephalon)
    Self.cephalon = cephalon
  }
}

/// Cephalon's macOS half: each concern is its own type, this only routes
/// the contract to them. See "Cephalon" in `macos/AGENTS.md`.
final class MacCephalon: CephalonHostApi {
  private let ghost = Ghost()
  private let capture: Capture
  private let input = Input()
  private let bar: Bar
  private let hotkey: Hotkey

  init(registrar: FlutterPluginRegistrar) {
    let callbacks = CephalonFlutterApi(binaryMessenger: registrar.messenger)
    capture = Capture(ghost: ghost, frames: callbacks)
    bar = Bar(registrar: registrar)
    hotkey = Hotkey { callbacks.hotkey { _ in } }
  }

  func displays(completion: @escaping (Result<[CephalonDisplay], Error>) -> Void) {
    completion(.success(Displays.all()))
  }

  func capture(
    display: Int64?, maxWidth: Int64?,
    completion: @escaping (Result<CephalonPicture, Error>) -> Void
  ) {
    capture.still(display: display, maxWidth: maxWidth, completion: completion)
  }

  func startFrames(display: Int64?, maxWidth: Int64?, fps: Double) throws {
    try capture.start(display: display, maxWidth: maxWidth, fps: fps)
  }

  func stopFrames() throws { capture.stop() }

  func act(
    action: CephalonAction, allowed: [CephalonPath],
    completion: @escaping (Result<CephalonPath, Error>) -> Void
  ) {
    input.act(action, allowed: allowed, completion: completion)
  }

  func describe(x: Double, y: Double) throws -> String? {
    input.describe(CGPoint(x: x, y: y))
  }

  func releaseAll(completion: @escaping (Result<Void, Error>) -> Void) {
    input.releaseAll()
    completion(.success(()))
  }

  func showGhost() throws { ghost.show() }

  func moveGhost(x: Double, y: Double, overMs: Int64) throws {
    ghost.move(to: CGPoint(x: x, y: y), over: Double(overMs) / 1000)
  }

  func hideGhost() throws { ghost.hide() }

  func permissions() throws -> CephalonPermissions { Permissions.current() }

  func request(permission: CephalonPermission) throws { Permissions.request(permission) }

  func enterBar(height: Double) throws { try bar.enter(height: height) }

  func leaveBar() throws { bar.leave() }

  func focusBar() throws { try bar.focus() }

  func registerHotkey(shortcut: String) throws { try hotkey.register(shortcut) }

  func unregisterHotkey() throws { hotkey.unregister() }
}
