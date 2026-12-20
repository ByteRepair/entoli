import AppKit

/// The system's own pointer and keyboard, driven with Core Graphics events
/// as the user's hardware would drive them. Every event is marked, so the
/// [Watcher] can tell them from the user's.
final class Input {
  init(ghost: Ghost) {
    self.ghost = ghost
  }

  /// Set on every event posted. "Cephalon" in ASCII.
  static let marker: Int64 = 0x4365_7068_616C_6F6E

  /// Two presses this close in time and place are one double click.
  private static let clickInterval: TimeInterval = 0.5
  private static let clickSlop: CGFloat = 4

  private let ghost: Ghost
  private let source = CGEventSource(stateID: .hidSystemState)
  private var keys: [KeyChord] = []
  private var buttons: Set<NativeButton> = []
  private var lastPress: (button: NativeButton, at: CGPoint, time: Date, count: Int64)?
  private var gliding: Timer?

  /// The running glide's completion, called however it ends: a glide
  /// stopped short still answers.
  private var glided: (() -> Void)?

  /// The modifiers held, which go on every event.
  private var flags: CGEventFlags {
    keys.reduce(into: CGEventFlags()) { $0.formUnion($1.flags) }
  }

  var location: CGPoint { CGEvent(source: nil)?.location ?? .zero }

  /// Moves the pointer to [to] in steps over [milliseconds], dragging the
  /// buttons held.
  func glide(to: CGPoint, milliseconds: Int64, done: @escaping () -> Void) {
    stopGliding()
    glided = done
    let from = location
    let seconds = max(Double(milliseconds) / 1000, 0)
    ghost.move(to: to, over: seconds)
    let start = Date()
    let step = { [weak self] (timer: Timer?) in
      guard let self else { return }
      let t = seconds == 0 ? 1 : min(Date().timeIntervalSince(start) / seconds, 1)
      // Eased like a hand: slow at both ends.
      let eased = t * t * (3 - 2 * t)
      self.movePointer(
        to: CGPoint(x: from.x + (to.x - from.x) * eased, y: from.y + (to.y - from.y) * eased))
      if t >= 1 { self.stopGliding() }
    }
    if seconds == 0 { return step(nil) }
    gliding = Timer.scheduledTimer(withTimeInterval: 1.0 / 120, repeats: true, block: step)
  }

  private func movePointer(to point: CGPoint) {
    let (type, button): (CGEventType, CGMouseButton) =
      if buttons.contains(.left) { (.leftMouseDragged, .left) }
      else if buttons.contains(.right) { (.rightMouseDragged, .right) }
      else if buttons.contains(.middle) { (.otherMouseDragged, .center) }
      else { (.mouseMoved, .left) }
    guard
      let event = CGEvent(
        mouseEventSource: source, mouseType: type, mouseCursorPosition: point,
        mouseButton: button)
    else { return }
    post(event)
  }

  func button(_ button: NativeButton, down: Bool) {
    let at = location
    var count: Int64 = 1
    if down {
      if let last = lastPress, last.button == button,
        Date().timeIntervalSince(last.time) < Self.clickInterval,
        hypot(last.at.x - at.x, last.at.y - at.y) <= Self.clickSlop
      {
        count = min(last.count + 1, 3)
      }
      lastPress = (button, at, Date(), count)
      buttons.insert(button)
    } else {
      count = lastPress?.button == button ? lastPress!.count : 1
      buttons.remove(button)
    }
    let (type, mouse): (CGEventType, CGMouseButton) =
      switch button {
      case .left: (down ? .leftMouseDown : .leftMouseUp, .left)
      case .right: (down ? .rightMouseDown : .rightMouseUp, .right)
      case .middle: (down ? .otherMouseDown : .otherMouseUp, .center)
      }
    guard
      let event = CGEvent(
        mouseEventSource: source, mouseType: type, mouseCursorPosition: at, mouseButton: mouse)
    else { return }
    event.setIntegerValueField(.mouseEventClickState, value: count)
    post(event)
  }

  /// Positive [dy] scrolls down and [dx] right; Core Graphics counts the
  /// other way.
  func scroll(dy: Int64, dx: Int64) {
    guard
      let event = CGEvent(
        scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
        wheel1: Int32(clamping: -dy), wheel2: Int32(clamping: -dx), wheel3: 0)
    else { return }
    post(event)
  }

  func key(_ chord: KeyChord, down: Bool) {
    if down {
      keys.append(chord)
    } else if let held = keys.lastIndex(where: { $0.code == chord.code }) {
      keys.remove(at: held)
    }
    keyEvent(chord.code, down: down, flags: flags.union(chord.flags), character: chord.character)
  }

  private func keyEvent(_ code: CGKeyCode, down: Bool, flags: CGEventFlags, character: String?) {
    guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
    else { return }
    event.flags = flags
    if let character {
      let units = Array(character.utf16)
      event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
    }
    post(event)
  }

  /// One key event pair a character, the character set on it, so the layout
  /// does not matter. Line breaks and tabs are their keys.
  func type(_ text: String, done: @escaping () -> Void) {
    DispatchQueue.global(qos: .userInitiated).async { [self] in
      for character in text {
        let named = character == "\t" ? "tab" : character.isNewline ? "enter" : nil
        if let named, let chord = KeyChord(named) {
          keyEvent(chord.code, down: true, flags: [], character: nil)
          keyEvent(chord.code, down: false, flags: [], character: nil)
        } else {
          keyEvent(0, down: true, flags: [], character: String(character))
          keyEvent(0, down: false, flags: [], character: String(character))
        }
        usleep(250)
      }
      DispatchQueue.main.async(execute: done)
    }
  }

  private func stopGliding() {
    gliding?.invalidate()
    gliding = nil
    let done = glided
    glided = nil
    done?()
  }

  func releaseAll() {
    stopGliding()
    for button in buttons { self.button(button, down: false) }
    for chord in keys.reversed() {
      keyEvent(chord.code, down: false, flags: [], character: nil)
    }
    keys.removeAll()
  }

  private func post(_ event: CGEvent) {
    event.setIntegerValueField(.eventSourceUserData, value: Self.marker)
    event.post(tap: .cghidEventTap)
  }
}
