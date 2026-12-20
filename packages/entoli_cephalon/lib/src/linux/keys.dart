/// Keys written like `ctrl+alt+space` or `enter`, as X keysyms (what the
/// RemoteDesktop portal presses) and as shortcut triggers (what the
/// GlobalShortcuts portal binds).
abstract final class Keys {
  /// Each modifier's trigger name (the XKB_MOD_NAME_* of xkbcommon) and
  /// keysym. `cmd`/`command` is the shortcut key written for a Mac: Control
  /// here and on Windows, so `cmd+c` copies on every desktop.
  static const _modifiers = <String, (String, int)>{
    "ctrl": ("CTRL", 0xffe3),
    "control": ("CTRL", 0xffe3),
    "alt": ("ALT", 0xffe9),
    "opt": ("ALT", 0xffe9),
    "option": ("ALT", 0xffe9),
    "shift": ("SHIFT", 0xffe1),
    "cmd": ("CTRL", 0xffe3),
    "command": ("CTRL", 0xffe3),
    "super": ("LOGO", 0xffeb),
    "meta": ("LOGO", 0xffeb),
    "win": ("LOGO", 0xffeb),
    "logo": ("LOGO", 0xffeb),
    "windows": ("LOGO", 0xffeb),
  };

  /// Keys by name: the keysym's name in xkbcommon-keysyms.h, and its value.
  static const _named = <String, (String, int)>{
    "space": ("space", 0x20),
    "enter": ("Return", 0xff0d),
    "return": ("Return", 0xff0d),
    "tab": ("Tab", 0xff09),
    "esc": ("Escape", 0xff1b),
    "escape": ("Escape", 0xff1b),
    "backspace": ("BackSpace", 0xff08),
    "delete": ("Delete", 0xffff),
    "del": ("Delete", 0xffff),
    "insert": ("Insert", 0xff63),
    "home": ("Home", 0xff50),
    "end": ("End", 0xff57),
    "pageup": ("Page_Up", 0xff55),
    "pagedown": ("Page_Down", 0xff56),
    "left": ("Left", 0xff51),
    "up": ("Up", 0xff52),
    "right": ("Right", 0xff53),
    "down": ("Down", 0xff54),
    ",": ("comma", 0x2c),
    ".": ("period", 0x2e),
    "/": ("slash", 0x2f),
    ";": ("semicolon", 0x3b),
    "'": ("apostrophe", 0x27),
    "-": ("minus", 0x2d),
    "=": ("equal", 0x3d),
    "+": ("plus", 0x2b),
    "[": ("bracketleft", 0x5b),
    "]": ("bracketright", 0x5d),
    "\\": ("backslash", 0x5c),
    "`": ("grave", 0x60),
    "!": ("exclam", 0x21),
    "\"": ("quotedbl", 0x22),
    "#": ("numbersign", 0x23),
    r"$": ("dollar", 0x24),
    "%": ("percent", 0x25),
    "&": ("ampersand", 0x26),
    "(": ("parenleft", 0x28),
    ")": ("parenright", 0x29),
    "*": ("asterisk", 0x2a),
    ":": ("colon", 0x3a),
    "<": ("less", 0x3c),
    ">": ("greater", 0x3e),
    "?": ("question", 0x3f),
    "@": ("at", 0x40),
    "^": ("asciicircum", 0x5e),
    "_": ("underscore", 0x5f),
    "{": ("braceleft", 0x7b),
    "|": ("bar", 0x7c),
    "}": ("braceright", 0x7d),
    "~": ("asciitilde", 0x7e),
    "minus": ("minus", 0x2d),
    "plus": ("plus", 0x2b),
    "equal": ("equal", 0x3d),
    "comma": ("comma", 0x2c),
    "period": ("period", 0x2e),
    "slash": ("slash", 0x2f),
    "arrowup": ("Up", 0xff52),
    "arrowdown": ("Down", 0xff54),
    "arrowleft": ("Left", 0xff51),
    "arrowright": ("Right", 0xff53),
    "page_up": ("Page_Up", 0xff55),
    "page_down": ("Page_Down", 0xff56),
    "pgup": ("Page_Up", 0xff55),
    "pgdn": ("Page_Down", 0xff56),
    "forwarddelete": ("Delete", 0xffff),
    "capslock": ("Caps_Lock", 0xffe5),
    "printscreen": ("Print", 0xff61),
    "menu": ("Menu", 0xff67),
    "help": ("Help", 0xff6a),
  };

  /// [shortcut] as the shortcuts specification writes a trigger, such as
  /// `CTRL+ALT+space`. Throws [ArgumentError] for a key it cannot name.
  static String trigger(String shortcut) {
    final (modifiers, key) = _split(shortcut);
    final names = {for (final modifier in modifiers) _modifier(modifier).$1};
    return [...names, _key(key).$1].join("+");
  }

  /// The keysyms [combo] presses, modifiers first.
  static List<int> keysyms(String combo) {
    final (modifiers, key) = _split(combo);
    return [
      for (final modifier in modifiers) _modifier(modifier).$2,
      _key(key).$2,
    ];
  }

  /// The keysym that types [rune].
  static int keysymOf(int rune) => switch (rune) {
    0x0a => 0xff0d,
    0x09 => 0xff09,
    // Latin-1 keysyms are their code points; the rest are offset.
    >= 0x20 && <= 0x7e || >= 0xa0 && <= 0xff => rune,
    _ => 0x01000000 | rune,
  };

  /// [combo]'s modifiers and its key; `ctrl++` holds the key `+`.
  static (List<String>, String) _split(String combo) {
    final text = combo.trim();
    if (text.isEmpty) throw ArgumentError.value(combo, "combo", "no key");
    final at = text.length < 2 ? -1 : text.lastIndexOf("+", text.length - 2);
    return (
      at < 0 ? const [] : text.substring(0, at).split("+"),
      text.substring(at + 1),
    );
  }

  static (String, int) _modifier(String name) =>
      _modifiers[name.trim().toLowerCase()] ??
      (throw ArgumentError.value(name, "modifier", "unknown modifier"));

  static (String, int) _key(String name) {
    final lower = name.toLowerCase();
    // A modifier is a key of its own where nothing follows it.
    final named = _named[lower] ?? _modifiers[lower];
    if (named != null) return named;
    final function = RegExp(r"^f([1-9]|1[0-9]|2[0-4])$").firstMatch(lower);
    if (function != null) {
      final n = int.parse(function[1]!);
      return ("F$n", 0xffbe + n - 1);
    }
    if (RegExp(r"^[a-z0-9]$").hasMatch(lower)) {
      return (lower, lower.codeUnitAt(0));
    }
    throw ArgumentError.value(name, "key", "unknown key");
  }
}
