import ApplicationServices

/// The first path: acting on the element under the point through the
/// accessibility tree, which needs neither pointer nor focus. Only two
/// things are done this way, the two the tree does as a click or typing
/// would: pressing a control with a single left click, and inserting text
/// into an editable field. Everything else is the targeted path's.
struct Accessibility {
  private static let pressable: Set<String> = [
    kAXButtonRole, kAXCheckBoxRole, kAXRadioButtonRole, kAXMenuItemRole, kAXMenuBarItemRole,
    kAXMenuButtonRole, kAXPopUpButtonRole, kAXDisclosureTriangleRole, "AXLink",
  ]
  /// What a click on a control often lands on: its label or its icon.
  private static let inside: Set<String> = [kAXStaticTextRole, kAXImageRole]
  private static let editable: Set<String> = [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole]

  let ownPid: pid_t
  private let systemWide = AXUIElementCreateSystemWide()

  init(ownPid: pid_t) {
    self.ownPid = ownPid
    // A hung app would otherwise hold the main thread for six seconds.
    AXUIElementSetMessagingTimeout(systemWide, 1)
  }

  /// Presses the control at [point], answering whether it did.
  func press(at point: CGPoint) -> Bool {
    guard var element = element(at: point) else { return false }
    for _ in 0..<3 {
      guard let role = string(element, kAXRoleAttribute) else { return false }
      if Self.pressable.contains(role) {
        guard actions(element).contains(kAXPressAction) else { return false }
        return AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
      }
      guard Self.inside.contains(role), let parent = self.element(element, kAXParentAttribute)
      else { return false }
      element = parent
    }
    return false
  }

  /// Inserts [text] at the selection of the field at [point], or of the
  /// focused field of [pid]'s app, answering whether the field took it.
  func insert(_ text: String, at point: CGPoint?, pid: pid_t?) -> Bool {
    var candidates: [AXUIElement] = []
    if let point, let element = element(at: point) { candidates.append(element) }
    if let pid, pid != ownPid {
      let app = AXUIElementCreateApplication(pid)
      AXUIElementSetMessagingTimeout(app, 1)
      if let focused = element(app, kAXFocusedUIElementAttribute) { candidates.append(focused) }
    }
    return candidates.contains { insert(text, into: $0) }
  }

  private func insert(_ text: String, into element: AXUIElement) -> Bool {
    guard owner(element) != ownPid,
      let role = string(element, kAXRoleAttribute), Self.editable.contains(role),
      string(element, kAXSubroleAttribute) != kAXSecureTextFieldSubrole
    else { return false }
    if text.isEmpty { return true }
    // Some apps answer success and change nothing, so the value is read back.
    let before = string(element, kAXValueAttribute)
    if settable(element, kAXSelectedTextAttribute),
      AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, text as CFString)
        == .success,
      string(element, kAXValueAttribute) != before
    {
      return true
    }
    // An empty field's whole value is the insertion; a full one's is not.
    guard before?.isEmpty ?? false, settable(element, kAXValueAttribute),
      AXUIElementSetAttributeValue(element, kAXValueAttribute as CFString, text as CFString)
        == .success
    else { return false }
    return string(element, kAXValueAttribute) == text
  }

  /// The element at desktop [point], never one of this app's.
  private func element(at point: CGPoint) -> AXUIElement? {
    var element: AXUIElement?
    guard
      AXUIElementCopyElementAtPosition(systemWide, Float(point.x), Float(point.y), &element)
        == .success,
      let element, owner(element) != ownPid
    else { return nil }
    AXUIElementSetMessagingTimeout(element, 1)
    return element
  }

  private func owner(_ element: AXUIElement) -> pid_t? {
    var pid: pid_t = 0
    return AXUIElementGetPid(element, &pid) == .success ? pid : nil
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

  private func actions(_ element: AXUIElement) -> [String] {
    var names: CFArray?
    guard AXUIElementCopyActionNames(element, &names) == .success else { return [] }
    return names as? [String] ?? []
  }

  private func settable(_ element: AXUIElement, _ name: String) -> Bool {
    var settable: DarwinBoolean = false
    return AXUIElementIsAttributeSettable(element, name as CFString, &settable) == .success
      && settable.boolValue
  }
}
