import AppKit

/// Where an action goes: the window under a point, the app keys go to when
/// no point says, and whether Entoli's own window is there.
final class TargetResolver {
  private let ownPid: pid_t
  /// The app keys go to when nothing says otherwise and Entoli is in front:
  /// the last other app the user had active.
  private var lastApp: pid_t?
  private var observer: NSObjectProtocol?

  init(ownPid: pid_t) {
    self.ownPid = ownPid
    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
    if front != ownPid { lastApp = front }
    observer = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
    ) { [weak self] note in
      let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
      guard let self, let pid = app?.processIdentifier, pid != self.ownPid else { return }
      self.lastApp = pid
    }
  }

  deinit {
    if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
  }

  /// The window under desktop [point], front to back, that is not this
  /// app's and not an overlay: nearly transparent, at or above the screen
  /// saver's level, or the window server's own.
  func window(at point: CGPoint) -> (pid: pid_t, window: CGWindowID)? {
    let overlay = Int(CGWindowLevelForKey(.screenSaverWindow))
    let windows =
      CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]
    for info in windows ?? [] {
      guard let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != ownPid,
        let number = info[kCGWindowNumber as String] as? CGWindowID,
        let bounds = (info[kCGWindowBounds as String] as? NSDictionary)
          .flatMap({ CGRect(dictionaryRepresentation: $0) }),
        bounds.contains(point),
        (info[kCGWindowAlpha as String] as? Double ?? 1) > 0.05,
        (info[kCGWindowLayer as String] as? Int ?? 0) < overlay,
        info[kCGWindowOwnerName as String] as? String != "Window Server"
      else { continue }
      return (pid, number)
    }
    return nil
  }

  /// The app keys or text go to: the one under [point], else [keyApp].
  func keyTarget(at point: CGPoint?) -> pid_t? {
    point.flatMap { window(at: $0)?.pid } ?? keyApp()
  }

  /// The app keys with no point go to: the active one, or the last other
  /// one active while Entoli is in front.
  func keyApp() -> pid_t? {
    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
    return front != ownPid ? front : lastApp
  }

  /// Whether one of this app's windows that takes clicks is at [point].
  func ownWindow(at point: CGPoint) -> Bool {
    let at = Displays.appKit(point)
    return NSApp.windows.contains {
      $0.isVisible && !$0.ignoresMouseEvents && $0.frame.contains(at)
    }
  }
}
