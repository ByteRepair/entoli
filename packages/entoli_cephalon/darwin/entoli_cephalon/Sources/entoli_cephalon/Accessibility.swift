import AppKit
import ApplicationServices

/// What the accessibility tree says of the desktop: the element that has
/// the keyboard and its selected text, and the element at a point. Read
/// only; Cephalon acts through the pointer and keyboard.
struct Accessibility {
  private let ownPid = ProcessInfo.processInfo.processIdentifier
  private let systemWide = AXUIElementCreateSystemWide()

  init() {
    // A hung app would otherwise hold the main thread for six seconds.
    AXUIElementSetMessagingTimeout(systemWide, 1)
  }

  func focus() -> NativeFocus {
    guard let element = element(systemWide, kAXFocusedUIElementAttribute) else {
      return NativeFocus()
    }
    let secure = string(element, kAXSubroleAttribute) == kAXSecureTextFieldSubrole
    return NativeFocus(
      element: describe(element),
      selectedText: secure ? nil : string(element, kAXSelectedTextAttribute))
  }

  /// The element at desktop [point], or the nearest one around it with a
  /// name, with its window and its app.
  func describe(at point: CGPoint) -> String? {
    var found: AXUIElement?
    guard
      AXUIElementCopyElementAtPosition(systemWide, Float(point.x), Float(point.y), &found)
        == .success,
      let found
    else { return nil }
    return describe(found)
  }

  private func describe(_ start: AXUIElement) -> String? {
    var element = start
    var pid: pid_t = 0
    guard AXUIElementGetPid(element, &pid) == .success, pid != ownPid else { return nil }
    AXUIElementSetMessagingTimeout(element, 1)
    let app = NSRunningApplication(processIdentifier: pid)?.localizedName ?? "an unknown app"
    let window = self.element(element, kAXWindowAttribute).flatMap {
      string($0, kAXTitleAttribute)
    }
    for _ in 0..<3 where name(element).isEmpty {
      guard let parent = self.element(element, kAXParentAttribute) else { break }
      element = parent
    }
    let role = string(element, kAXRoleDescriptionAttribute) ?? "element"
    return "\(role) \"\(name(element))\" in \(app), window \"\(window ?? "")\""
  }

  private func name(_ element: AXUIElement) -> String {
    let label = string(element, kAXRoleAttribute) == kAXStaticTextRole ? kAXValueAttribute : nil
    return [kAXTitleAttribute, kAXDescriptionAttribute, label].compactMap { $0 }
      .compactMap { string(element, $0) }.first { !$0.isEmpty } ?? ""
  }

  private func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success
      ? value : nil
  }

  private func string(_ element: AXUIElement, _ name: String) -> String? {
    value(element, name) as? String
  }

  private func element(_ element: AXUIElement, _ name: String) -> AXUIElement? {
    guard let value = value(element, name), CFGetTypeID(value) == AXUIElementGetTypeID()
    else { return nil }
    return unsafeDowncast(value, to: AXUIElement.self)
  }
}
