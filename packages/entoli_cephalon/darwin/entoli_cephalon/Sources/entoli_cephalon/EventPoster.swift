import AppKit

/// Where an event goes: a process's window or the system's real pointer.
enum EventRoute: Equatable {
  case process(pid_t, CGWindowID)
  case real
}

/// Builds and posts Cephalon's events, marked so anything watching the event
/// stream can tell them from the user's.
final class EventPoster {
  init(held: HeldInput) {
    self.held = held
  }

  /// Set on every event posted. "Cephalon" in ASCII.
  static let marker: Int64 = 0x4365_7068_616C_6F6E

  private let held: HeldInput
  private let privateSource = CGEventSource(stateID: .privateState)
  private let realSource = CGEventSource(stateID: .combinedSessionState)

  private func source(for route: EventRoute) -> CGEventSource? {
    route == .real ? realSource : privateSource
  }

  func key(_ chord: KeyChord, down: Bool, flags: CGEventFlags, to route: EventRoute) {
    keyboardEvent(
      virtualKey: chord.code, down: down, flags: flags, character: chord.character, to: route)
  }

  private func keyboardEvent(
    virtualKey: CGKeyCode, down: Bool, flags: CGEventFlags, character: String?,
    to route: EventRoute
  ) {
    guard
      let event = CGEvent(
        keyboardEventSource: source(for: route), virtualKey: virtualKey, keyDown: down)
    else { return }
    event.flags = flags
    if let character {
      let units = Array(character.utf16)
      event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
    }
    post(event, to: route)
  }

  /// One key event pair per character, the character set on it, so the
  /// layout does not matter. Line breaks and tabs are their keys.
  func type(_ text: String, to route: EventRoute) {
    for character in text {
      if character == "\n" || character == "\r\n" || character == "\t",
        let key = KeyChord(character == "\t" ? "tab" : "enter")
      {
        self.key(key, down: true, flags: [], to: route)
        self.key(key, down: false, flags: [], to: route)
        continue
      }
      for down in [true, false] {
        keyboardEvent(
          virtualKey: 0, down: down, flags: [], character: String(character), to: route)
      }
    }
  }

  func mouse(
    _ type: CGEventType, button: CephalonButton, at point: CGPoint, to route: EventRoute,
    clicks: Int64 = 1
  ) {
    let mouseButton: CGMouseButton =
      switch button {
      case .left: .left
      case .right: .right
      case .middle: .center
      }
    guard
      let event = CGEvent(
        mouseEventSource: source(for: route), mouseType: type, mouseCursorPosition: point,
        mouseButton: mouseButton)
    else { return }
    event.flags = held.flags
    event.setIntegerValueField(.mouseEventClickState, value: clicks)
    if case .process(_, let window) = route, window != 0 {
      event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(window))
      event.setIntegerValueField(
        .mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(window))
    }
    post(event, to: route)
  }

  func scroll(_ action: CephalonAction, at point: CGPoint, to route: EventRoute) {
    // Positive dy scrolls down and positive dx right, as on the web; Core
    // Graphics counts the other way.
    guard
      let event = CGEvent(
        scrollWheelEvent2Source: source(for: route), units: .line, wheelCount: 2,
        wheel1: Self.wheel(action.dy), wheel2: Self.wheel(action.dx), wheel3: 0)
    else { return }
    event.location = point
    event.flags = held.flags
    post(event, to: route)
  }

  /// [value] negated and clamped without overflowing `Int64`.
  private static func wheel(_ value: Int64?) -> Int32 {
    let bounded = min(max(value ?? 0, Int64(Int32.min)), Int64(Int32.max))
    return Int32(clamping: -bounded)
  }

  private func post(_ event: CGEvent, to route: EventRoute) {
    event.setIntegerValueField(.eventSourceUserData, value: Self.marker)
    switch route {
    case .process(let pid, _): event.postToPid(pid)
    case .real: event.post(tap: .cghidEventTap)
    }
  }
}
