import "package:flutter/foundation.dart";

/// Whether a tutorial is running, for the app's global keybindings to stand
/// down while one is. The guide's route blocks the page, but the app's own
/// shortcut handler listens to the hardware keyboard outside the focus tree.
abstract final class TutorialSession {
  static int _depth = 0;
  static final _active = ValueNotifier<bool>(false);

  /// True while any tutorial is on screen.
  static bool get active => _depth > 0;

  /// Whether a tutorial is on screen, for widgets that should follow it.
  static ValueListenable<bool> get activeListenable => _active;

  static void enter() {
    _depth++;
    if (_depth == 1) _active.value = true;
  }

  static void leave() {
    if (_depth == 0) return;
    _depth--;
    if (_depth == 0) _active.value = false;
  }
}
