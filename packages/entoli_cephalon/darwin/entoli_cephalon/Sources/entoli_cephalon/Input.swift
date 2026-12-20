import AppKit

/// Runs actions by the first allowed path that can: the accessibility tree,
/// then events posted to the process under the point (which leave the
/// user's pointer where it is), then the system's own pointer and keyboard,
/// put back where the user had it afterwards. Nothing is ever sent to this
/// app's own process.
final class Input {
  private let ownPid = ProcessInfo.processInfo.processIdentifier
  private let accessibility: Accessibility
  private let held = HeldInput()
  private let poster: EventPoster
  private let resolver: TargetResolver

  init() {
    accessibility = Accessibility(ownPid: ownPid)
    poster = EventPoster(held: held)
    resolver = TargetResolver(ownPid: ownPid)
  }

  func describe(_ point: CGPoint) -> String? { accessibility.describe(at: point) }

  func act(
    _ action: CephalonAction, allowed: [CephalonPath],
    completion: @escaping (Result<CephalonPath, Error>) -> Void
  ) {
    do {
      guard AXIsProcessTrusted() else { throw Failures.denied("Accessibility") }
      // A held button's drag and release go where it went down, whatever is
      // under the point now — but never onto Entoli's own window.
      let heldRoute = held.route(for: action)
      let keyPid =
        action.kind == .key || action.kind == .text ? resolver.keyTarget(at: Self.point(action))
        : nil
      if let heldRoute {
        if heldRoute == .real {
          let point = try Self.required(action)
          if resolver.ownWindow(at: point) {
            if action.kind == .button, action.down == false {
              releaseHeldReal(action.button ?? .left)
            }
            completion(.failure(Failures.ownWindow))
            return
          }
        } else {
          pointer(action, at: try Self.required(action), to: heldRoute)
          completion(.success(.targeted))
          return
        }
      } else if allowed.contains(.accessibility), viaAccessibility(action, keyPid: keyPid) {
        completion(.success(.accessibility))
        return
      } else if allowed.contains(.targeted), try targeted(action, keyPid: keyPid) {
        completion(.success(.targeted))
        return
      }
      guard allowed.contains(.realPointer) else {
        completion(.failure(Failures.needsRealPointer))
        return
      }
      try real(action, keyPid: keyPid) { error in
        completion(error.map { .failure($0) } ?? .success(.realPointer))
      }
    } catch {
      completion(.failure(error))
    }
  }

  /// Lets go of a real held button at its last point outside Entoli.
  private func releaseHeldReal(_ button: CephalonButton) {
    guard let prior = held.releaseButton(button) else { return }
    poster.mouse(Self.types(button).up, button: button, at: prior.at, to: .real)
    held.endRealPointerIfNoneHeld()
  }

  func releaseAll() {
    let released = held.releaseAll()
    for key in released.keys {
      poster.key(key.chord, down: false, flags: [], to: key.route)
    }
    for (button, state) in released.buttons {
      poster.mouse(Self.types(button).up, button: button, at: state.at, to: state.route)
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

  private func real(
    _ action: CephalonAction, keyPid: pid_t?, done: @escaping (Error?) -> Void
  ) throws {
    switch action.kind {
    case .move, .button, .click, .scroll:
      let point = try Self.required(action)
      // The real pointer clicks whatever is on top, which may be the bar.
      guard !resolver.ownWindow(at: point) else { throw Failures.ownWindow }
      held.beginRealPointer()
      pointer(action, at: point, to: .real)
      // A beat for the app to read the pointer where the event put it.
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
        self.held.endRealPointerIfNoneHeld()
        done(nil)
      }
    case .key, .text:
      let front = resolver.front()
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
        guard self.resolver.front() == wanted else {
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
      if dragged.isEmpty {
        poster.mouse(.mouseMoved, button: .left, at: point, to: route)
      } else {
        for button in dragged {
          poster.mouse(Self.types(button).drag, button: button, at: point, to: route)
        }
      }
    case .button:
      if action.down == true {
        poster.mouse(.mouseMoved, button: .left, at: point, to: route)
        poster.mouse(types.down, button: button, at: point, to: route)
        held.pressButton(button, at: point, on: route)
        return
      }
      if let prior = held.releaseButton(button), prior.at != point {
        poster.mouse(types.drag, button: button, at: point, to: prior.route)
      }
      poster.mouse(types.up, button: button, at: point, to: route)
    case .click:
      poster.mouse(.mouseMoved, button: .left, at: point, to: route)
      for click in 1...min(max(Int64(1), action.count ?? 1), 3) {
        poster.mouse(types.down, button: button, at: point, to: route, clicks: click)
        poster.mouse(types.up, button: button, at: point, to: route, clicks: click)
      }
    case .scroll:
      poster.mouse(.mouseMoved, button: .left, at: point, to: route)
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
