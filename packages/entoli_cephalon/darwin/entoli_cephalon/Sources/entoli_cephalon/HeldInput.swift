import AppKit

/// What Cephalon holds down: keys and buttons, where each went, and where
/// the user's pointer was before a real button went down and stayed down.
final class HeldInput {
  struct Key {
    let chord: KeyChord
    let route: EventRoute
  }

  struct Button {
    let route: EventRoute
    /// Where the pointer is now, moved by drags.
    var at: CGPoint
  }

  private(set) var keys: [Key] = []
  private(set) var buttons: [CephalonButton: Button] = [:]

  /// Bumped by [releaseAll], so a run waiting on activation knows it was
  /// stopped.
  private(set) var releases = 0
  private var home: CGPoint?

  /// The modifiers held, which go on every event sent.
  var flags: CGEventFlags {
    keys.reduce(into: CGEventFlags()) { $0.formUnion($1.chord.flags) }
  }

  /// The route of the held button [action] drags or releases, if any.
  func route(for action: CephalonAction) -> EventRoute? {
    switch action.kind {
    case .move:
      return [CephalonButton.left, .right, .middle]
        .compactMap { buttons[$0]?.route }
        .first
    case .button where action.down == false: return buttons[action.button ?? .left]?.route
    default: return nil
    }
  }

  func holdKey(_ chord: KeyChord, on route: EventRoute) {
    keys.append(Key(chord: chord, route: route))
  }

  func pressButton(_ button: CephalonButton, at point: CGPoint, on route: EventRoute) {
    buttons[button] = Button(route: route, at: point)
  }

  /// Removes [button] and answers where it was held, if it was.
  func releaseButton(_ button: CephalonButton) -> Button? {
    buttons.removeValue(forKey: button)
  }

  /// The buttons held on [route], moved to [point]: a drag.
  func dragged(on route: EventRoute, to point: CGPoint) -> [CephalonButton] {
    let dragged = buttons.keys.filter { buttons[$0]?.route == route }
    for button in dragged { buttons[button]?.at = point }
    return dragged
  }

  /// Remembers where the user's pointer was before a real button goes down.
  func beginRealPointer() {
    if home == nil { home = CGEvent(source: nil)?.location }
  }

  /// Puts the pointer back once no real button is held.
  func endRealPointerIfNoneHeld() {
    if buttons.values.allSatisfy({ $0.route != .real }) { goHome() }
  }

  /// Lets go of everything held and answers what was held, keys in the
  /// order to release them.
  func releaseAll() -> (keys: [Key], buttons: [(button: CephalonButton, state: Button)]) {
    releases += 1
    let releasedKeys = Array(keys.reversed())
    let releasedButtons = buttons.map { (button: $0.key, state: $0.value) }
    keys.removeAll()
    buttons.removeAll()
    return (releasedKeys, releasedButtons)
  }

  func goHome() {
    guard let home else { return }
    self.home = nil
    CGWarpMouseCursorPosition(home)
    // A warp freezes the pointer for a moment unless reassociated.
    CGAssociateMouseAndMouseCursorPosition(1)
  }
}
