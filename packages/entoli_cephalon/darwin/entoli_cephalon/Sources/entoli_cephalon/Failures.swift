import Foundation

/// The errors the macOS half raises, with the codes the Dart side maps.
enum Failures {
  static let ownWindow = CephalonError(
    code: "ownWindow", message: "Only Entoli's own window is there", details: nil)
  static let notFront = CephalonError(
    code: "notFront", message: "The app did not come to the front", details: nil)
  static let released = CephalonError(
    code: "released", message: "Stopped before the keys were sent", details: nil)
  static let noWindow = CephalonError(
    code: "noWindow", message: "Entoli's window is not open", details: nil)
  static let needsRealPointer = CephalonError(
    code: "needsRealPointer", message: "Only the real pointer would do", details: nil)
  static let captureFailed = CephalonError(
    code: "capture", message: "The display could not be captured", details: nil)

  static func denied(_ what: String) -> CephalonError {
    CephalonError(code: "denied", message: "\(what) is not allowed", details: nil)
  }

  static func invalid(_ message: String) -> CephalonError {
    CephalonError(code: "invalid", message: message, details: nil)
  }

  static func shortcutTaken(_ shortcut: String, _ status: OSStatus) -> CephalonError {
    CephalonError(
      code: "taken", message: "\(shortcut) is taken by another app", details: Int(status))
  }

  static func hotkey(_ status: OSStatus) -> CephalonError {
    CephalonError(
      code: "hotkey", message: "The shortcut could not be listened for", details: Int(status))
  }
}
