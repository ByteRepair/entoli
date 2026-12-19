import FlutterMacOS
import Foundation

public final class EntoliCephalonPlugin: NSObject, FlutterPlugin {
  public static func register(with registrar: FlutterPluginRegistrar) {
    CephalonHostApiSetup.setUp(
      binaryMessenger: registrar.messenger, api: MacCephalon())
  }
}

/// Filled in by the macOS half; every call answers unimplemented until then.
final class MacCephalon: CephalonHostApi {
  private func missing() -> CephalonError {
    CephalonError(code: "unimplemented", message: nil, details: nil)
  }

  func displays(completion: @escaping (Result<[CephalonDisplay], Error>) -> Void) {
    completion(.failure(missing()))
  }

  func capture(
    display: Int64?, maxWidth: Int64?,
    completion: @escaping (Result<CephalonPicture, Error>) -> Void
  ) { completion(.failure(missing())) }

  func startFrames(display: Int64?, maxWidth: Int64?, fps: Double) throws { throw missing() }
  func stopFrames() throws { throw missing() }

  func act(
    action: CephalonAction, allowed: [CephalonPath],
    completion: @escaping (Result<CephalonPath, Error>) -> Void
  ) { completion(.failure(missing())) }

  func releaseAll(completion: @escaping (Result<Void, Error>) -> Void) {
    completion(.failure(missing()))
  }

  func showGhost() throws { throw missing() }
  func moveGhost(x: Double, y: Double, overMs: Int64) throws { throw missing() }
  func hideGhost() throws { throw missing() }
  func permissions() throws -> CephalonPermissions { throw missing() }
  func request(permission: CephalonPermission) throws { throw missing() }
  func enterBar(height: Double) throws { throw missing() }
  func leaveBar() throws { throw missing() }
  func focusBar() throws { throw missing() }
  func registerHotkey(shortcut: String) throws { throw missing() }
  func unregisterHotkey() throws { throw missing() }
}
