import Carbon.HIToolbox

/// A system-wide shortcut through Carbon's hot keys, the one public API
/// that takes a key combination while another app is active without asking
/// for Input Monitoring.
final class Hotkey {
  private let pressed: () -> Void
  private var hotKey: EventHotKeyRef?
  private var handler: EventHandlerRef?

  init(pressed: @escaping () -> Void) {
    self.pressed = pressed
  }

  deinit {
    unregister()
    if let handler { RemoveEventHandler(handler) }
  }

  func register(_ shortcut: String) throws {
    guard let chord = KeyChord(shortcut), !chord.modifierOnly, chord.carbonModifiers != 0
    else {
      throw Failures.invalid("\(shortcut) is not a shortcut")
    }
    try installHandler()
    let id = EventHotKeyID(signature: OSType(0x4345_5048), id: 1)  // "CEPH"
    var fresh: EventHotKeyRef?
    let status = RegisterEventHotKey(
      UInt32(chord.code), chord.carbonModifiers, id, GetApplicationEventTarget(), 0, &fresh)
    guard status == noErr, let fresh else {
      if status == OSStatus(eventHotKeyExistsErr) {
        throw Failures.shortcutTaken(shortcut, status)
      }
      throw Failures.hotkey(status)
    }
    unregister()
    hotKey = fresh
  }

  func unregister() {
    if let hotKey { UnregisterEventHotKey(hotKey) }
    hotKey = nil
  }

  private func installHandler() throws {
    guard handler == nil else { return }
    var type = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    let status = InstallEventHandler(
      GetApplicationEventTarget(),
      { _, _, context in
        guard let context else { return OSStatus(eventNotHandledErr) }
        Unmanaged<Hotkey>.fromOpaque(context).takeUnretainedValue().pressed()
        return noErr
      }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
    guard status == noErr else {
      throw Failures.hotkey(status)
    }
  }
}
