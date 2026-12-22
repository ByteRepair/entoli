import "dart:async";

import "package:flutter/foundation.dart";
import "package:flutter/services.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/agent_browser.dart";

/// The keys that insert nothing or something other than their label, by their
/// DOM names and legacy keyCodes.
final Map<
  LogicalKeyboardKey,
  (String key, String code, int keyCode, String? text)
>
_named = {
  LogicalKeyboardKey.enter: ("Enter", "Enter", 13, "\r"),
  LogicalKeyboardKey.numpadEnter: ("Enter", "NumpadEnter", 13, "\r"),
  LogicalKeyboardKey.backspace: ("Backspace", "Backspace", 8, null),
  LogicalKeyboardKey.tab: ("Tab", "Tab", 9, null),
  LogicalKeyboardKey.escape: ("Escape", "Escape", 27, null),
  LogicalKeyboardKey.delete: ("Delete", "Delete", 46, null),
  LogicalKeyboardKey.space: (" ", "Space", 32, " "),
  LogicalKeyboardKey.arrowLeft: ("ArrowLeft", "ArrowLeft", 37, null),
  LogicalKeyboardKey.arrowUp: ("ArrowUp", "ArrowUp", 38, null),
  LogicalKeyboardKey.arrowRight: ("ArrowRight", "ArrowRight", 39, null),
  LogicalKeyboardKey.arrowDown: ("ArrowDown", "ArrowDown", 40, null),
  LogicalKeyboardKey.home: ("Home", "Home", 36, null),
  LogicalKeyboardKey.end: ("End", "End", 35, null),
  LogicalKeyboardKey.pageUp: ("PageUp", "PageUp", 33, null),
  LogicalKeyboardKey.pageDown: ("PageDown", "PageDown", 34, null),
  LogicalKeyboardKey.shiftLeft: ("Shift", "ShiftLeft", 16, null),
  LogicalKeyboardKey.shiftRight: ("Shift", "ShiftRight", 16, null),
  LogicalKeyboardKey.controlLeft: ("Control", "ControlLeft", 17, null),
  LogicalKeyboardKey.controlRight: ("Control", "ControlRight", 17, null),
  LogicalKeyboardKey.altLeft: ("Alt", "AltLeft", 18, null),
  LogicalKeyboardKey.altRight: ("Alt", "AltRight", 18, null),
  LogicalKeyboardKey.metaLeft: ("Meta", "MetaLeft", 91, null),
  LogicalKeyboardKey.metaRight: ("Meta", "MetaRight", 91, null),
};

/// The editing command a shortcut stands for, named alongside as a synthesized
/// key runs none; paste is the card's own.
String? _command(String letter, {required bool shift}) => switch (letter) {
  "a" => "selectAll",
  "c" => "copy",
  "x" => "cut",
  "z" => shift ? "redo" : "undo",
  "y" => "redo",
  _ => null,
};

/// The DOM's modifier bits for what is held: 1 Alt, 2 Ctrl, 4 Meta, 8 Shift.
int browserModifiers({
  required bool alt,
  required bool control,
  required bool meta,
  required bool shift,
}) => (alt ? 1 : 0) | (control ? 2 : 0) | (meta ? 4 : 0) | (shift ? 8 : 0);

/// A key press as the page should receive it, or null for one it has no name
/// for; [shortcut] turns a letter into a command rather than text.
BrowserKey? browserKeyDown(
  KeyEvent event, {
  required int modifiers,
  required bool shortcut,
}) {
  final named = _named[event.logicalKey];
  if (named != null) {
    final (key, code, keyCode, text) = named;
    return BrowserKey(
      down: true,
      key: key,
      code: code,
      keyCode: keyCode,
      text: shortcut ? null : text,
      modifiers: modifiers,
    );
  }
  final character = event.character;
  if (character == null || character.isEmpty || character.codeUnitAt(0) < 32) {
    // Ctrl held makes some platforms report a control character; the key's
    // label is still the letter.
    final label = event.logicalKey.keyLabel;
    if (label.length != 1) return null;
    return _printable(
      label.toLowerCase(),
      modifiers: modifiers,
      shortcut: true,
      shift: modifiers & 8 != 0,
    );
  }
  return _printable(
    character,
    modifiers: modifiers,
    shortcut: shortcut,
    shift: modifiers & 8 != 0,
  );
}

BrowserKey _printable(
  String character, {
  required int modifiers,
  required bool shortcut,
  required bool shift,
}) {
  final upper = character.toUpperCase();
  final letter = RegExp(r"^[A-Z]$").hasMatch(upper);
  final digit = RegExp(r"^[0-9]$").hasMatch(character);
  final command = shortcut
      ? _command(character.toLowerCase(), shift: shift)
      : null;
  return BrowserKey(
    down: true,
    key: character,
    code: letter
        ? "Key$upper"
        : digit
        ? "Digit$character"
        : "",
    keyCode: letter || digit ? upper.codeUnitAt(0) : 0,
    text: shortcut ? null : character,
    modifiers: modifiers,
    commands: [?command],
  );
}

/// The press of the platform's shortcut for [letter], as the card's menu sends
/// it.
BrowserKey browserShortcut(String letter, {required bool mac}) => _printable(
  letter,
  modifiers: browserModifiers(
    alt: false,
    control: !mac,
    meta: mac,
    shift: false,
  ),
  shortcut: true,
  shift: false,
);

BrowserKey browserKeyUp(BrowserKey down, {required int modifiers}) =>
    BrowserKey(
      down: false,
      key: down.key,
      code: down.code,
      keyCode: down.keyCode,
      modifiers: modifiers,
    );

/// The editing a page's menu offers, against the user's clipboard rather
/// than the page's.
extension BrowserEditing on BrowserTab {
  /// The page's selection onto the user's clipboard. Asked before anything
  /// else is sent, so a cut sent after still finds it selected.
  Future<void> copySelection() async {
    final selected = await selectedText();
    if (selected != null) {
      await Clipboard.setData(ClipboardData(text: selected));
    }
  }

  Future<void> pasteClipboard() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    if (text != null && text.isNotEmpty) await insertText(text);
  }

  Future<void> pressShortcut(String letter, {required bool mac}) async {
    final down = browserShortcut(letter, mac: mac);
    await key(down);
    await key(browserKeyUp(down, modifiers: down.modifiers));
  }
}

enum PageEdit { cut, copy, paste, selectAll }

/// The user's keys and edits at a page; a press is held under its caller's id,
/// as a key's character is not reported on release.
class BrowserKeyboard {
  BrowserKeyboard(this._tab);

  final BrowserTab Function() _tab;
  final _held = <Object, BrowserKey>{};

  static bool get mac => defaultTargetPlatform == TargetPlatform.macOS;

  void down(
    Object id,
    KeyEvent event, {
    required int modifiers,
    required bool shortcut,
  }) {
    final letter = event.logicalKey;
    if (shortcut && letter == LogicalKeyboardKey.keyV) {
      if (event is KeyDownEvent) edit(PageEdit.paste);
      return;
    }
    if (shortcut &&
        event is KeyDownEvent &&
        (letter == LogicalKeyboardKey.keyC ||
            letter == LogicalKeyboardKey.keyX)) {
      _send(_tab().copySelection);
    }
    final key = browserKeyDown(event, modifiers: modifiers, shortcut: shortcut);
    if (key == null) return;
    _held[id] = key;
    _send(() => _tab().key(key));
  }

  void up(Object id, {required int modifiers}) {
    final down = _held.remove(id);
    if (down != null) {
      _send(() => _tab().key(browserKeyUp(down, modifiers: modifiers)));
    }
  }

  void edit(PageEdit action) {
    final tab = _tab();
    switch (action) {
      case PageEdit.cut:
        _send(tab.copySelection);
        _send(() => tab.pressShortcut("x", mac: mac));
      case PageEdit.copy:
        _send(tab.copySelection);
        _send(() => tab.pressShortcut("c", mac: mac));
      case PageEdit.paste:
        _send(tab.pasteClipboard);
      case PageEdit.selectAll:
        _send(() => tab.pressShortcut("a", mac: mac));
    }
  }

  static void _send(Future<void> Function() send) => unawaited(
    send().catchError((Object e) {
      logFailure("browser", "input to the page failed", e);
    }),
  );
}
