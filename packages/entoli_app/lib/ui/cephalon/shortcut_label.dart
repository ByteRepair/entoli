import "package:flutter/foundation.dart"
    show TargetPlatform, defaultTargetPlatform;
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../providers.dart";

/// The shortcut that brings the bar forward, the platform's own. Empty where
/// nothing can be driven.
String cephalonShortcut(WidgetRef ref) =>
    ref.watch(cephalonProvider).hotkey?.fallback ?? "";

/// The keys of [shortcut], written like `ctrl+alt+space`, as this platform
/// prints them: symbols on a Mac, words elsewhere.
List<String> shortcutCaps(String shortcut, {TargetPlatform? platform}) {
  final mac = (platform ?? defaultTargetPlatform) == TargetPlatform.macOS;
  return [
    for (final key in shortcut.split("+"))
      if (key.trim().isNotEmpty) _keyLabel(key.trim().toLowerCase(), mac),
    // `ctrl++`: a last `+` is the key itself.
    if (shortcut.trimRight().endsWith("+")) "+",
  ];
}

String _keyLabel(String key, bool mac) => switch (key) {
  "ctrl" || "control" => mac ? "⌃" : "Ctrl",
  "alt" || "opt" || "option" => mac ? "⌥" : "Alt",
  "cmd" || "command" || "meta" || "super" => mac ? "⌘" : "Super",
  "shift" => mac ? "⇧" : "Shift",
  "space" => "Space",
  _ =>
    key.length == 1
        ? key.toUpperCase()
        : key[0].toUpperCase() + key.substring(1),
};
