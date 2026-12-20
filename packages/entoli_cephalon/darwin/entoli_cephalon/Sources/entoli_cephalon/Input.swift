import AppKit

/// Runs actions by the first allowed path that can: the accessibility tree,
/// then events posted to the process under the point (which leave the
/// user's pointer where it is), then the system's own pointer and keyboard,
/// put back where the user had it afterwards. Nothing is ever sent to this
/// app's own process.
final class Input {
  private let ownPid = ProcessInfo.processInfo.processIdentifier
  private let accessibility: Accessibility
  private let poster = EventPoster()
  private let resolver: TargetResolver
  private let held = HeldInput()

  init() {
    accessibility = Accessibility(ownPid: ownPid)
    resolver = TargetResolver(ownPid: ownPid)
  }

  func act(
    _ action: CephalonAction, allowed: [CephalonPath],
    completion: @escaping (Result<CephalonPath, Error>) -> Void
  ) {
    do {
      guard AXIsProcessTrusted() else { throw Failures.denied("Accessibility") }
      // A held button's drag and release go where it went down, whatever is
      // under the point now.
      let heldRoute = held.route(for: action)
      let keyPid =
        action.kind == .key || action.kind == .text ? resolver.keyTarget(at: Self.point(action))
        : nil
      if let heldRoute {
        if heldRoute == .real {
          guard allowed.contains(.realPointer) else {
            completion(.failure(Failures.needsRealPointer))
            return
          }
          try real(action, keyPid: keyPid, held: true) { error in
            completion(error.map { .failure($0) } ?? .success(.realPointer))
          }
        } else {
          pointer(action, at: try Self.required(action), to: heldRoute)
          completion(.success(.targeted))
        }
      } else if allowed.contains(.accessibility), viaAccessibility(action, keyPid: keyPid) {
        completion(.success(.accessibility))
      } else if allowed.contains(.targeted), try targeted(action, keyPid: keyPid) {
        completion(.success(.targeted))
      } else if allowed.contains(.realPointer) {
        try real(action, keyPid: keyPid, held: false) { error in
          completion(error.map { .failure($0) } ?? .success(.realPointer))
        }
      } else {
        completion(.failure(Failures.needsRealPointer))
      }
    } catch {
      completion(.failure(error))
    }
  }

  func releaseAll() {
    let released = held.releaseAll()
    for key in released.keys {
      poster.key(key.chord, down: false, flags: [], to: key.route)
    }
    for (button, state) in released.buttons {
      poster.mouse(Self.types(button).up, button: button, at: state.at, to: state.route, flags: [])
    }
    held.goHome()
  }

  // MARK: The paths

  private func viaAccessibility(_ action: CephalonAction, keyPid: pid_t?) -> Bool {
    switch action.kind {
    case .click:
      guard (action.button ?? .left) == .left, (action.count ?? 1) == 1,
        let point = Self.point(action)
      else { return false }
      return accessibility.press(at: point)
    case .text:
      return accessibility.insert(action.text ?? "", at: Self.point(action), pid: keyPid)
    case .move, .button, .scroll, .key:
      return false
    }
  }

  /// Answers false where there is nothing under the point to send to.
  private func targeted(_ action: CephalonAction, keyPid: pid_t?) throws -> Bool {
    switch action.kind {
    case .move, .button, .click, .scroll:
      let point = try Self.required(action)
      guard let target = resolver.window(at: point) else { return false }
      pointer(action, at: point, to: .process(target.pid, target.window))
      return true
    case .key, .text:
      guard let keyPid else { return false }
      try keys(action, to: .process(keyPid, 0))
      return true
    }
  }

  /// [held] is true for a drag or release of a button that went down the
  /// real way: it stays on the real pointer even over Entoli's own window.
  private func real(
    _ action: CephalonAction, keyPid: pid_t?, held: Bool, done: @escaping (Error?) -> Void
  ) throws {
    switch action.kind {
    case .move, .button, .click, .scroll:
      let point = try Self.required(action)
      // The real pointer clicks whatever is on top, which may be the bar,
      // unless this is a held button's own drag or release.
      if !held && resolver.ownWindow(at: point) { throw Failures.ownWindow }
      self.held.beginRealPointer()
      pointer(action, at: point, to: .real)
      // A beat for the app to read the pointer where the event put it.
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
        self.held.endRealPointerIfNoneHeld()
        done(nil)
      }
    case .key, .text:
      let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
      guard let wanted = keyPid else { throw Failures.ownWindow }
      if front == wanted {
        try keys(action, to: .real)
        done(nil)
        return
      }
      // The keyboard's focus is the active app's: hand activation over first.
      guard let app = NSRunningApplication(processIdentifier: wanted) else {
        throw Failures.ownWindow
      }
      NSApp.yieldActivation(to: app)
      app.activate()
      let run = self.held.releases
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
        guard self.held.releases == run else {
          done(Failures.released)
          return
        }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == wanted else {
          done(Failures.notFront)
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

  private func pointer(_ action: CephalonAction, at point: CGPoint, to route: EventRoute) {
    let button = action.button ?? .left
    let types = Self.types(button)
    switch action.kind {
    case .move:
      let dragged = held.dragged(on: route, to: point)
      if let draggedButton = dragged.first {
        poster.mouse(
          Self.types(draggedButton).drag, button: draggedButton, at: point, to: route,
          flags: held.flags)
      } else {
        poster.mouse(.mouseMoved, button: .left, at: point, to: route, flags: held.flags)
      }
    case .button:
      if action.down == true {
        poster.mouse(.mouseMoved, button: .left, at: point, to: route, flags: held.flags)
        poster.mouse(types.down, button: button, at: point, to: route, flags: held.flags)
        held.pressButton(button, at: point, on: route)
        return
      }
      if let prior = held.releaseButton(button), prior.at != point {
        poster.mouse(types.drag, button: button, at: point, to: prior.route, flags: held.flags)
      }
      poster.mouse(types.up, button: button, at: point, to: route, flags: held.flags)
    case .click:
      poster.mouse(.mouseMoved, button: .left, at: point, to: route, flags: held.flags)
      for click in 1...max(Int64(1), action.count ?? 1) {
        poster.mouse(
          types.down, button: button, at: point, to: route, flags: held.flags, clicks: click)
        poster.mouse(
          types.up, button: button, at: point, to: route, flags: held.flags, clicks: click)
      }
    case .scroll:
      poster.mouse(.mouseMoved, button: .left, at: point, to: route, flags: held.flags)
      poster.scroll(action, at: point, to: route)
    case .key, .text:
      break
    }
  }

  private func keys(_ action: CephalonAction, to route: EventRoute) throws {
    if action.kind == .text {
      poster.type(action.text ?? "", to: route)
      return
    }
    guard let chord = action.key.flatMap(KeyChord.init) else {
      throw Failures.invalid("Unknown key \(action.key ?? "")")
    }
    let flags = held.flags.union(chord.flags)
    poster.key(chord, down: true, flags: flags, to: route)
    if action.hold == true {
      held.holdKey(chord, on: route)
    } else {
      poster.key(chord, down: false, flags: flags, to: route)
    }
  }

  private static func point(_ action: CephalonAction) -> CGPoint? {
    guard let x = action.x, let y = action.y else { return nil }
    return CGPoint(x: x, y: y)
  }

  private static func required(_ action: CephalonAction) throws -> CGPoint {
    guard let point = point(action) else {
      throw Failures.invalid("The action needs a point")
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
