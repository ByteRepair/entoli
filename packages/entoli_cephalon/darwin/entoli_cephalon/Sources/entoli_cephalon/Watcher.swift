import AppKit

/// The user's own pointer and keyboard, heard through an event tap: what
/// [Input] posts is marked and passed over. While confirming, Tab and
/// Escape are the user's answer, kept from every app.
final class Watcher {
  init(ghost: Ghost, touched: @escaping (_ scope: String, _ key: String?) -> Void) {
    self.ghost = ghost
    self.touched = touched
  }

  private let ghost: Ghost
  private let touched: (String, String?) -> Void
  private var tap: CFMachPort?
  private var source: CFRunLoopSource?
  private var last: [String: Date] = [:]
  var confirming = false

  /// A touch a scope at most this often.
  private static let every: TimeInterval = 0.2
  private static let tab: Int64 = 48
  private static let escape: Int64 = 53

  func start() {
    guard tap == nil else { return }
    let types: [CGEventType] = [
      .mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseDragged,
      .rightMouseDragged, .scrollWheel, .keyDown, .flagsChanged,
    ]
    let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
    guard
      let tap = CGEvent.tapCreate(
        tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
        eventsOfInterest: mask,
        callback: { _, type, event, context in
          guard let context else { return Unmanaged.passUnretained(event) }
          let watcher = Unmanaged<Watcher>.fromOpaque(context).takeUnretainedValue()
          return watcher.heard(type, event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque())
    else { return }
    let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
    CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    CGEvent.tapEnable(tap: tap, enable: true)
    self.tap = tap
    self.source = source
  }

  func stop() {
    if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
    if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
    tap = nil
    source = nil
  }

  private func heard(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
      if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
      return Unmanaged.passUnretained(event)
    }
    if event.getIntegerValueField(.eventSourceUserData) == Input.marker {
      return Unmanaged.passUnretained(event)
    }
    let keyboard = type == .keyDown || type == .flagsChanged
    if keyboard, confirming, type == .keyDown {
      let code = event.getIntegerValueField(.keyboardEventKeycode)
      if code == Self.tab || code == Self.escape {
        touched("keyboard", code == Self.tab ? "tab" : "escape")
        return nil
      }
    }
    if !keyboard { ghost.move(to: event.location, over: 0) }
    let scope = keyboard ? "keyboard" : "pointer"
    let now = Date()
    if now.timeIntervalSince(last[scope] ?? .distantPast) >= Self.every {
      last[scope] = now
      touched(scope, nil)
    }
    return Unmanaged.passUnretained(event)
  }
}
