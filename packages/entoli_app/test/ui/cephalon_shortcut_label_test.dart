import "package:entoli_app/ui/cephalon/shortcut_label.dart";
import "package:flutter/foundation.dart" show TargetPlatform;
import "package:flutter_test/flutter_test.dart";

void main() {
  test("a Mac prints symbols, others words", () {
    expect(shortcutCaps("ctrl+alt+cmd+space", platform: TargetPlatform.macOS), [
      "⌃",
      "⌥",
      "⌘",
      "Space",
    ]);
    expect(shortcutCaps("ctrl+alt+space", platform: TargetPlatform.linux), [
      "Ctrl",
      "Alt",
      "Space",
    ]);
  });

  test("a last + is the key itself", () {
    expect(shortcutCaps("ctrl++", platform: TargetPlatform.macOS), ["⌃", "+"]);
    expect(shortcutCaps("ctrl++", platform: TargetPlatform.windows), [
      "Ctrl",
      "+",
    ]);
    expect(shortcutCaps("+", platform: TargetPlatform.linux), ["+"]);
  });
}
