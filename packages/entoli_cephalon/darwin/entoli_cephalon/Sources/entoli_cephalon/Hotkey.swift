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
    guard let chord = KeyChord(shortcut), chord.carbonModifiers != 0 else {
      throw CephalonError(
        code: "invalid", message: "\(shortcut) is not a shortcut", details: nil)
    }
    unregister()
    try installHandler()
    let id = EventHotKeyID(signature: OSType(0x4345_5048), id: 1)  // "CEPH"
    let status = RegisterEventHotKey(
      UInt32(chord.code), chord.carbonModifiers, id, GetApplicationEventTarget(), 0, &hotKey)
    guard status == noErr else {
      hotKey = nil
      throw CephalonError(
        code: "taken", message: "\(shortcut) is taken by another app", details: Int(status))
    }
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
      throw CephalonError(
        code: "hotkey", message: "The shortcut could not be listened for", details: Int(status))
    }
  }
}
