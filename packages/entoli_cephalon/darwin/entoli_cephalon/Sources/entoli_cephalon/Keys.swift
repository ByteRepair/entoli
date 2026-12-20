import Carbon.HIToolbox
import CoreGraphics

/// A key and its modifiers, written like `cmd+shift+t`, `enter` or
/// `ctrl+alt+cmd+space` (alt is option). Key codes are the ANSI layout's.
struct KeyChord {
  let code: CGKeyCode
  let flags: CGEventFlags
  /// The character a plain press types, set on the event so the user's
  /// layout does not change it. Left off with a modifier, whose shortcut
  /// apps match by key code.
  let character: String?

  /// Whether the chord names a modifier alone, which is no shortcut.
  var modifierOnly: Bool {
    Self.modifiers.values.contains { $0.code == code }
  }

  /// The modifiers in Carbon's terms, for `RegisterEventHotKey`.
  var carbonModifiers: UInt32 {
    var modifiers = 0
    if flags.contains(.maskCommand) { modifiers |= cmdKey }
    if flags.contains(.maskAlternate) { modifiers |= optionKey }
    if flags.contains(.maskControl) { modifiers |= controlKey }
    if flags.contains(.maskShift) { modifiers |= shiftKey }
    return UInt32(modifiers)
  }

  init?(_ text: String) {
    var names = text.lowercased().split(separator: "+", omittingEmptySubsequences: false)
      .map { $0.trimmingCharacters(in: .whitespaces) }
    // `cmd++` and a lone `+`.
    if names.count >= 2, names.suffix(2).allSatisfy(\.isEmpty) {
      names.removeLast(2)
      names.append("+")
    }
    guard let last = names.popLast(), !last.isEmpty else { return nil }
    var flags: CGEventFlags = []
    for name in names {
      guard let modifier = Self.modifiers[name] else { return nil }
      flags.insert(modifier.flag)
    }
    if let modifier = Self.modifiers[last] {
      code = modifier.code
      self.flags = flags.union(modifier.flag)
      character = nil
      return
    }
    guard let key = Self.keys[last] ?? Self.shifted[last].map({ (code: $0, typed: true) })
    else { return nil }
    let typed = last.count == 1 ? last : Self.typed[last]
    var character = key.typed ? typed : nil
    if Self.shifted[last] != nil {
      flags.insert(.maskShift)
    } else if flags.contains(.maskShift) {
      // What shift makes of a key other than a letter is the layout's.
      character = typed.flatMap { $0.first?.isLetter == true ? $0.uppercased() : nil }
    }
    code = key.code
    self.flags = flags
    let plain = flags.isDisjoint(with: [.maskCommand, .maskControl, .maskAlternate])
    self.character = plain ? character : nil
  }

  private static let modifiers: [String: (code: CGKeyCode, flag: CGEventFlags)] = [
    "cmd": (code(kVK_Command), .maskCommand), "command": (code(kVK_Command), .maskCommand),
    "meta": (code(kVK_Command), .maskCommand), "super": (code(kVK_Command), .maskCommand),
    "win": (code(kVK_Command), .maskCommand),
    "ctrl": (code(kVK_Control), .maskControl), "control": (code(kVK_Control), .maskControl),
    "alt": (code(kVK_Option), .maskAlternate), "option": (code(kVK_Option), .maskAlternate),
    "opt": (code(kVK_Option), .maskAlternate),
    "shift": (code(kVK_Shift), .maskShift),
    "fn": (code(kVK_Function), .maskSecondaryFn),
  ]

  /// Names to key codes; `typed` where a plain press types a character.
  private static let keys: [String: (code: CGKeyCode, typed: Bool)] = {
    var keys: [String: (code: CGKeyCode, typed: Bool)] = [:]
    let typed: [String: Int] = [
      "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E,
      "f": kVK_ANSI_F, "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J,
      "k": kVK_ANSI_K, "l": kVK_ANSI_L, "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O,
      "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R, "s": kVK_ANSI_S, "t": kVK_ANSI_T,
      "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X, "y": kVK_ANSI_Y,
      "z": kVK_ANSI_Z,
      "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3, "4": kVK_ANSI_4,
      "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9,
      "-": kVK_ANSI_Minus, "minus": kVK_ANSI_Minus, "=": kVK_ANSI_Equal,
      "equal": kVK_ANSI_Equal, "[": kVK_ANSI_LeftBracket, "]": kVK_ANSI_RightBracket,
      "\\": kVK_ANSI_Backslash, ";": kVK_ANSI_Semicolon, "'": kVK_ANSI_Quote,
      ",": kVK_ANSI_Comma, "comma": kVK_ANSI_Comma, ".": kVK_ANSI_Period,
      "period": kVK_ANSI_Period, "/": kVK_ANSI_Slash, "slash": kVK_ANSI_Slash,
      "`": kVK_ANSI_Grave, "space": kVK_Space,
    ]
    let untyped: [String: Int] = [
      "enter": kVK_Return, "return": kVK_Return, "tab": kVK_Tab,
      "escape": kVK_Escape, "esc": kVK_Escape, "backspace": kVK_Delete,
      "delete": kVK_ForwardDelete, "del": kVK_ForwardDelete,
      "forwarddelete": kVK_ForwardDelete, "up": kVK_UpArrow, "down": kVK_DownArrow,
      "left": kVK_LeftArrow, "right": kVK_RightArrow, "arrowup": kVK_UpArrow,
      "arrowdown": kVK_DownArrow, "arrowleft": kVK_LeftArrow, "arrowright": kVK_RightArrow,
      "home": kVK_Home, "end": kVK_End, "pageup": kVK_PageUp, "pagedown": kVK_PageDown,
      "capslock": kVK_CapsLock, "help": kVK_Help,
      // What a PC keyboard's Insert is on a Mac.
      "insert": kVK_Help,
      "f1": kVK_F1, "f2": kVK_F2, "f3": kVK_F3, "f4": kVK_F4, "f5": kVK_F5, "f6": kVK_F6,
      "f7": kVK_F7, "f8": kVK_F8, "f9": kVK_F9, "f10": kVK_F10, "f11": kVK_F11,
      "f12": kVK_F12, "f13": kVK_F13, "f14": kVK_F14, "f15": kVK_F15, "f16": kVK_F16,
      "f17": kVK_F17, "f18": kVK_F18, "f19": kVK_F19, "f20": kVK_F20,
    ]
    for (name, key) in typed { keys[name] = (code(key), true) }
    for (name, key) in untyped { keys[name] = (code(key), false) }
    return keys
  }()

  /// Characters that are their key with shift on the ANSI layout.
  private static let shifted: [String: CGKeyCode] = [
    "+": code(kVK_ANSI_Equal), "plus": code(kVK_ANSI_Equal), "_": code(kVK_ANSI_Minus),
    "{": code(kVK_ANSI_LeftBracket), "}": code(kVK_ANSI_RightBracket),
    "|": code(kVK_ANSI_Backslash), ":": code(kVK_ANSI_Semicolon),
    "\"": code(kVK_ANSI_Quote), "<": code(kVK_ANSI_Comma), ">": code(kVK_ANSI_Period),
    "?": code(kVK_ANSI_Slash), "~": code(kVK_ANSI_Grave),
  ]

  /// What the named typing keys type.
  private static let typed: [String: String] = [
    "minus": "-", "equal": "=", "comma": ",", "period": ".", "slash": "/", "space": " ",
    "plus": "+",
  ]

  private static func code(_ key: Int) -> CGKeyCode { CGKeyCode(key) }
}
