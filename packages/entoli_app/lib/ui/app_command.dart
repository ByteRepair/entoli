import "package:flutter/foundation.dart";
import "package:flutter/services.dart";
import "package:flutter/widgets.dart";

import "../app/app_items.dart";
import "../core/platform/form_factor.dart";
export "../app/app_items.dart";

bool get appleKeyboard => isApple;

/// Whether the menu bar stays on screen whatever the user does; not
/// iPadOS's, which hides until asked for.
bool get menuBarAlwaysShown => defaultTargetPlatform == TargetPlatform.macOS;

extension AppKeyCaps on AppKey {
  LogicalKeyboardKey? get logicalKey => switch (char) {
    "," => LogicalKeyboardKey.comma,
    "." => LogicalKeyboardKey.period,
    final char => LogicalKeyboardKey.findKeyByKeyId(char.codeUnitAt(0)),
  };

  List<String> get caps {
    final cap = logicalKey!.keyLabel;
    return appleKeyboard
        ? ["⌘", if (alt) "⌥", if (shift) "⇧", cap]
        : ["Ctrl", if (alt) "Alt", if (shift) "Shift", cap];
  }
}

extension AppItemKeys on AppItem {
  LogicalKeyboardKey? get logicalKey => key?.logicalKey;

  SingleActivator? get activator => switch ((key, logicalKey)) {
    (final key?, final logical?) => SingleActivator(
      logical,
      meta: appleKeyboard,
      control: !appleKeyboard,
      shift: key.shift,
      alt: key.alt,
    ),
    _ => null,
  };
}

/// The item [event]'s keys make, if any; every modifier must match, so
/// Ctrl+Shift+N is not also Ctrl+N.
AppItem? appItemOf(KeyEvent event) => appItems
    .where(
      (c) => c.activator?.accepts(event, HardwareKeyboard.instance) ?? false,
    )
    .firstOrNull;
