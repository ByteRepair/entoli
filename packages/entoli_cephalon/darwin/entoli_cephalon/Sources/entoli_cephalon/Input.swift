import AppKit

/// Runs actions by the first allowed path that can: the accessibility tree,
/// then events posted to the process under the point (which leave the
/// user's pointer where it is), then the system's own pointer and keyboard,
/// put back where the user had it afterwards. Nothing is ever sent to this
/// app's own process.
final class Input {
  /// Set on every event posted, so anything watching the event stream can
  /// tell Cephalon's from the user's. "Cephalon" in ASCII.
  static let marker: Int64 = 0x4365_7068_616C_6F6E

  private enum Route: Equatable {
    case process(pid_t, CGWindowID)
    case real
  }

  private struct HeldKey {
    let chord: KeyChord
    let route: Route
  }

  private struct HeldButton {
    let route: Route
    /// Where the pointer is now, moved by drags.
    var at: CGPoint
  }

  private let ownPid = ProcessInfo.processInfo.processIdentifier
  private let accessibility: Accessibility
  /// Targeted events' own state, so the user's held modifiers stay out of
  /// them.
  private let privateSource = CGEventSource(stateID: .privateState)
  private let realSource = CGEventSource(stateID: .combinedSessionState)
  private var heldKeys: [HeldKey] = []
  private var heldButtons: [CephalonButton: HeldButton] = [:]
  /// Bumped by [releaseAll], so a run waiting on activation knows it was
  /// stopped.
  private var releases = 0
  /// Where the user's pointer was before a real button went down and
  /// stayed down.
  private var home: CGPoint?
  /// The app keys go to when nothing says otherwise and Entoli is in
  /// front: the last other app the user had active.
  private var lastApp: pid_t?
  private var observer: NSObjectProtocol?

  init() {
    accessibility = Accessibility(ownPid: ownPid)
    privateSource?.userData = Self.marker
    realSource?.userData = Self.marker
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

  func act(
    _ action: CephalonAction, allowed: [CephalonPath],
    completion: @escaping (Result<CephalonPath, Error>) -> Void
  ) {
    do {
      guard AXIsProcessTrusted() else { throw CephalonError.denied("Accessibility") }
      // A held button's drag and release go where it went down, whatever is
      // under the point now.
      if let held = heldRoute(action) {
        if held == .real {
          guard allowed.contains(.realPointer) else { throw CephalonError.needsRealPointer }
          try real(action) { error in
            completion(error.map { .failure($0) } ?? .success(.realPointer))
          }
        } else {
          pointer(action, at: try Self.required(action), to: held)
          completion(.success(.targeted))
        }
      } else if allowed.contains(.accessibility), viaAccessibility(action) {
        completion(.success(.accessibility))
      } else if allowed.contains(.targeted), try targeted(action) {
        completion(.success(.targeted))
      } else if allowed.contains(.realPointer) {
        try real(action) { error in
          completion(error.map { .failure($0) } ?? .success(.realPointer))
        }
      } else {
        completion(.failure(CephalonError.needsRealPointer))
      }
    } catch {
      completion(.failure(error))
    }
  }

  func releaseAll() {
    releases += 1
    for held in heldKeys.reversed() {
      post(key: held.chord, down: false, flags: [], to: held.route)
    }
    heldKeys.removeAll()
    for (button, held) in heldButtons {
      post(mouse: Self.types(button).up, button: button, at: held.at, to: held.route)
    }
    heldButtons.removeAll()
    goHome()
  }

  // MARK: The paths

  /// The route of the held button [action] drags or releases, if any.
  private func heldRoute(_ action: CephalonAction) -> Route? {
    switch action.kind {
    case .move: heldButtons.values.first?.route
    case .button where action.down != true: heldButtons[action.button ?? .left]?.route
    default: nil
    }
  }

  private func viaAccessibility(_ action: CephalonAction) -> Bool {
    switch action.kind {
    case .click:
      guard (action.button ?? .left) == .left, (action.count ?? 1) == 1,
        let point = Self.point(action)
      else { return false }
      return accessibility.press(at: point)
    case .text:
      let point = Self.point(action)
      let pid = point.flatMap { window(at: $0)?.pid } ?? keyApp()
      return accessibility.insert(action.text ?? "", at: point, pid: pid)
    case .move, .button, .scroll, .key:
      return false
    }
  }

  /// Answers false where there is nothing under the point to send to.
  private func targeted(_ action: CephalonAction) throws -> Bool {
    switch action.kind {
    case .move, .button, .click, .scroll:
      let point = try Self.required(action)
      guard let target = window(at: point) else { return false }
      pointer(action, at: point, to: .process(target.pid, target.window))
      return true
    case .key, .text:
      let pid = Self.point(action).flatMap { window(at: $0)?.pid } ?? keyApp()
      guard let pid else { return false }
      try keys(action, to: .process(pid, 0))
      return true
    }
  }

  private func real(_ action: CephalonAction, done: @escaping (Error?) -> Void) throws {
    switch action.kind {
    case .move, .button, .click, .scroll:
      let point = try Self.required(action)
      // The real pointer clicks whatever is on top, which may be the bar.
      guard !ownWindow(at: point) else { throw Self.ownWindowError }
      if home == nil { home = CGEvent(source: nil)?.location }
      pointer(action, at: point, to: .real)
      // A beat for the app to read the pointer where the event put it.
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
        if self.heldButtons.values.allSatisfy({ $0.route != .real }) { self.goHome() }
        done(nil)
      }
    case .key, .text:
      let wanted = Self.point(action).flatMap { window(at: $0)?.pid } ?? keyApp()
      let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
      guard let wanted else { throw Self.ownWindowError }
      if front == wanted {
        try keys(action, to: .real)
        done(nil)
        return
      }
      // The keyboard's focus is the active app's: hand activation over first.
      guard let app = NSRunningApplication(processIdentifier: wanted) else {
        throw Self.ownWindowError
      }
      NSApp.yieldActivation(to: app)
      app.activate()
      let run = releases
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
        guard self.releases == run else {
          done(Self.releasedError)
          return
        }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == wanted else {
          done(Self.notFrontError)
          return
        }
        do {
          try self.keys(action, to: .real)
          done(nil)
        } catch {
          done(error)
        }
      }
    }
  }

  // MARK: Events

  private func pointer(_ action: CephalonAction, at point: CGPoint, to route: Route) {
    let button = action.button ?? .left
    let types = Self.types(button)
    switch action.kind {
    case .move:
      let dragged = heldButtons.keys.filter { heldButtons[$0]?.route == route }
      for held in dragged { heldButtons[held]?.at = point }
      if let held = dragged.first {
        post(mouse: Self.types(held).drag, button: held, at: point, to: route)
      } else {
        post(mouse: .mouseMoved, button: .left, at: point, to: route)
      }
    case .button:
      if action.down != false {
        post(mouse: .mouseMoved, button: .left, at: point, to: route)
        post(mouse: types.down, button: button, at: point, to: route)
      }
      if action.down == true {
        heldButtons[button] = HeldButton(route: route, at: point)
        return
      }
      if let held = heldButtons.removeValue(forKey: button), held.at != point {
        post(mouse: types.drag, button: button, at: point, to: held.route)
      }
      post(mouse: types.up, button: button, at: point, to: route)
    case .click:
      post(mouse: .mouseMoved, button: .left, at: point, to: route)
      for click in 1...max(Int64(1), action.count ?? 1) {
        post(mouse: types.down, button: button, at: point, to: route, clicks: click)
        post(mouse: types.up, button: button, at: point, to: route, clicks: click)
      }
    case .scroll:
      post(mouse: .mouseMoved, button: .left, at: point, to: route)
      // Positive dy scrolls down and positive dx right, as on the web;
      // Core Graphics counts the other way.
      let source = route == .real ? realSource : privateSource
      guard
        let event = CGEvent(
          scrollWheelEvent2Source: source, units: .line, wheelCount: 2,
          wheel1: Int32(clamping: -(action.dy ?? 0)), wheel2: Int32(clamping: -(action.dx ?? 0)),
          wheel3: 0)
      else { return }
      event.location = point
      post(event, to: route)
    case .key, .text:
      break
    }
  }

  private func keys(_ action: CephalonAction, to route: Route) throws {
    if action.kind == .text {
      type(action.text ?? "", to: route)
      return
    }
    guard let chord = action.key.flatMap(KeyChord.init) else {
      throw CephalonError(
        code: "invalid", message: "Unknown key \(action.key ?? "")", details: nil)
    }
    let flags = heldFlags.union(chord.flags)
    if action.down != false { post(key: chord, down: true, flags: flags, to: route) }
    if action.down == true {
      heldKeys.append(HeldKey(chord: chord, route: route))
      return
    }
    heldKeys.removeAll { $0.chord.code == chord.code && $0.route == route }
    post(key: chord, down: false, flags: heldFlags.union(chord.flags), to: route)
  }

  /// One key event pair per character, the character set on it, so the
  /// layout does not matter. Line breaks and tabs are their keys.
  private func type(_ text: String, to route: Route) {
    let source = route == .real ? realSource : privateSource
    for character in text {
      if character == "\n" || character == "\r\n" || character == "\t",
        let key = KeyChord(character == "\t" ? "tab" : "enter")
      {
        post(key: key, down: true, flags: [], to: route)
        post(key: key, down: false, flags: [], to: route)
        continue
      }
      let units = Array(String(character).utf16)
      for down in [true, false] {
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
        else { continue }
        event.flags = []
        event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
        post(event, to: route)
      }
    }
  }

  private var heldFlags: CGEventFlags {
    heldKeys.reduce(into: CGEventFlags()) { $0.formUnion($1.chord.flags) }
  }

  private func post(key: KeyChord, down: Bool, flags: CGEventFlags, to route: Route) {
    let source = route == .real ? realSource : privateSource
    guard let event = CGEvent(keyboardEventSource: source, virtualKey: key.code, keyDown: down)
    else { return }
    event.flags = flags
    if let character = key.character {
      let units = Array(character.utf16)
      event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
    }
    post(event, to: route)
  }

  private func post(
    mouse type: CGEventType, button: CephalonButton, at point: CGPoint, to route: Route,
    clicks: Int64 = 1
  ) {
    let source = route == .real ? realSource : privateSource
    let mouseButton: CGMouseButton =
      switch button {
      case .left: .left
      case .right: .right
      case .middle: .center
      }
    guard
      let event = CGEvent(
        mouseEventSource: source, mouseType: type, mouseCursorPosition: point,
        mouseButton: mouseButton)
    else { return }
    event.flags = heldFlags
    event.setIntegerValueField(.mouseEventClickState, value: clicks)
    if case .process(_, let window) = route, window != 0 {
      event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(window))
      event.setIntegerValueField(
        .mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(window))
    }
    post(event, to: route)
  }

  private func post(_ event: CGEvent, to route: Route) {
    event.setIntegerValueField(.eventSourceUserData, value: Self.marker)
    switch route {
    case .process(let pid, _): event.postToPid(pid)
    case .real: event.post(tap: .cghidEventTap)
    }
  }

  // MARK: Where things go

  /// The window under desktop [point], front to back, that is not this
  /// app's and not an overlay: nearly transparent, at or above the screen
  /// saver's level, or the window server's own.
  private func window(at point: CGPoint) -> (pid: pid_t, window: CGWindowID)? {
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

  /// The app keys with no point go to: the active one, or the last other
  /// one active while Entoli is in front.
  private func keyApp() -> pid_t? {
    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
    return front != ownPid ? front : lastApp
  }

  /// Whether one of this app's windows that takes clicks is at [point].
  private func ownWindow(at point: CGPoint) -> Bool {
    let at = Displays.appKit(point)
    return NSApp.windows.contains {
      $0.isVisible && !$0.ignoresMouseEvents && $0.frame.contains(at)
    }
  }

  private func goHome() {
    guard let home else { return }
    self.home = nil
    CGWarpMouseCursorPosition(home)
    // A warp freezes the pointer for a moment unless reassociated.
    CGAssociateMouseAndMouseCursorPosition(1)
  }

  private static let ownWindowError = CephalonError(
    code: "ownWindow", message: "Only Entoli's own window is there", details: nil)
  private static let notFrontError = CephalonError(
    code: "notFront", message: "The app did not come to the front", details: nil)
  private static let releasedError = CephalonError(
    code: "released", message: "Stopped before the keys were sent", details: nil)

  private static func point(_ action: CephalonAction) -> CGPoint? {
    guard let x = action.x, let y = action.y else { return nil }
    return CGPoint(x: x, y: y)
  }

  private static func required(_ action: CephalonAction) throws -> CGPoint {
    guard let point = point(action) else {
      throw CephalonError(code: "invalid", message: "The action needs a point", details: nil)
    }
    return point
  }

  private static func types(
    _ button: CephalonButton
  ) -> (down: CGEventType, up: CGEventType, drag: CGEventType) {
    switch button {
    case .left: (.leftMouseDown, .leftMouseUp, .leftMouseDragged)
    case .right: (.rightMouseDown, .rightMouseUp, .rightMouseDragged)
    case .middle: (.otherMouseDown, .otherMouseUp, .otherMouseDragged)
    }
  }
}
