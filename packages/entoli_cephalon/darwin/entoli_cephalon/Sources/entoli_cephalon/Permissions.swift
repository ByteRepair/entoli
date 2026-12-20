import AppKit
import ApplicationServices

/// Screen Recording for capture, and Accessibility for the tree and for
/// posting events. Neither can be granted from inside the app: asking shows
/// the system's prompt where there is one, then the pane in System Settings.
enum Permissions {
  static func current() -> CephalonPermissions {
    CephalonPermissions(
      screen: CGPreflightScreenCaptureAccess() || seesWindowTitles(), input: AXIsProcessTrusted())
  }

  /// Whether another app's window gives its title, which only Screen Recording
  /// shows. The preflight goes on answering what it first did until the app
  /// restarts, so a grant made meanwhile is seen only here.
  private static func seesWindowTitles() -> Bool {
    let listed = CGWindowListCopyWindowInfo(
      [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
    let own = Int(ProcessInfo.processInfo.processIdentifier)
    return (listed as? [[String: Any]] ?? []).contains { window in
      window[kCGWindowLayer as String] as? Int == 0
        && window[kCGWindowOwnerPID as String] as? Int != own
        && !(window[kCGWindowName as String] as? String ?? "").isEmpty
    }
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
