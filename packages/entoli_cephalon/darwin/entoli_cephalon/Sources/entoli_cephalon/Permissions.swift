import AppKit
import ApplicationServices

/// Screen Recording for capture, and Accessibility for the tree and for
/// posting events. Neither can be granted from inside the app: asking shows
/// the system's prompt where there is one, then the pane in System Settings.
enum Permissions {
  static func current() -> CephalonPermissions {
    CephalonPermissions(screen: CGPreflightScreenCaptureAccess(), input: AXIsProcessTrusted())
  }

  static func request(_ permission: CephalonPermission) {
    switch permission {
    case .screen:
      if CGRequestScreenCaptureAccess() { return }
      open("Privacy_ScreenCapture")
    case .input:
      let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
      if AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary) { return }
      open("Privacy_Accessibility")
    }
  }

  private static func open(_ pane: String) {
    guard
      let url = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")
    else { return }
    NSWorkspace.shared.open(url)
  }
}
