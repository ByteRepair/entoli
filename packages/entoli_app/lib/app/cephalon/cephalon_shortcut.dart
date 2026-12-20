import "dart:async";

import "package:entoli_core/model/cephalon/cephalon_window.dart";
import "package:entoli_core/model/log.dart";

/// The system-wide shortcut that raises Cephalon's bar, where this desktop
/// has one. Failing to hold it never fails the session: the bar still works.
class CephalonShortcut {
  CephalonShortcut({this.hotkey, this.window});

  final CephalonHotkey? hotkey;
  final CephalonWindow? window;

  StreamSubscription<void>? _presses;
  bool _held = false;

  /// Holds the fallback shortcut and brings the bar forward when it is
  /// pressed.
  Future<void> hold({required bool Function() closed}) async {
    final hotkey = this.hotkey;
    final window = this.window;
    if (hotkey == null || window == null) return;
    final shortcut = hotkey.fallback;
    try {
      await hotkey.register(shortcut);
      if (closed()) {
        await _drop();
        return;
      }
      _held = true;
      _presses = hotkey.activated.listen((_) => unawaited(window.focusBar()));
    } catch (e) {
      // The bar still works; it is only harder to reach.
      logFailure("cephalon", "the shortcut $shortcut was refused", e);
    }
  }

  /// Stops listening and drops the shortcut where it is held.
  Future<void> release() async {
    await _presses?.cancel();
    _presses = null;
    if (!_held) return;
    _held = false;
    await _drop();
  }

  Future<void> _drop() async {
    final hotkey = this.hotkey!;
    try {
      await hotkey.unregister();
    } catch (e) {
      logFailure(
        "cephalon",
        "could not drop the shortcut ${hotkey.fallback}",
        e,
      );
    }
  }
}
