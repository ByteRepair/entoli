import Foundation

/// The errors the macOS half raises; Dart reads their messages.
enum Failures {
  static let noWindow = PigeonError(
    code: "noWindow", message: "Entoli's window is not open", details: nil)
  static let captureFailed = PigeonError(
    code: "capture", message: "The display could not be captured", details: nil)

  static func denied(_ what: String) -> PigeonError {
    PigeonError(code: "denied", message: "\(what) is not allowed", details: nil)
  }

  static func invalid(_ message: String) -> PigeonError {
    PigeonError(code: "invalid", message: message, details: nil)
  }

  static func shortcutTaken(_ shortcut: String, _ status: OSStatus) -> PigeonError {
    PigeonError(code: "taken", message: "\(shortcut) is taken by another app", details: nil)
  }

  static func hotkey(_ status: OSStatus) -> PigeonError {
    PigeonError(
      code: "hotkey", message: "The shortcut could not be registered (\(status))", details: nil)
  }
}
