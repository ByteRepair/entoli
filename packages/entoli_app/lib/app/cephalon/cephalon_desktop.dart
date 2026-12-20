import "dart:async";

import "package:entoli_cephalon/entoli_cephalon.dart" show Cephalon;
import "package:entoli_core/model/log.dart";

/// How tall the bar is, in logical pixels: voice mode's dock, whole.
const cephalonBarHeight = 300.0;

/// What a session holds of this desktop: the window as the bar, the shortcut
/// that raises it, and whatever keys, buttons and pictures the driver took.
class CephalonDesktop {
  CephalonDesktop(this._cephalon);

  final Cephalon _cephalon;
  StreamSubscription<void>? _presses;
  bool _inBar = false;
  bool _released = false;

  /// Makes the window the bar and holds the shortcut, giving back what it
  /// took where it was [release]d meanwhile.
  Future<void> take() async {
    final Cephalon(:window, :hotkey) = _cephalon;
    await window.enterBar(height: cephalonBarHeight);
    if (_released) return await _quietly("leave the bar", window.leaveBar);
    _inBar = true;
    try {
      await hotkey.register(hotkey.fallback);
      if (_released) {
        return await _quietly("drop the shortcut", hotkey.unregister);
      }
      _presses = hotkey.activated.listen((_) => unawaited(raise()));
    } catch (e) {
      // The bar still works; it is only harder to reach.
      logFailure("cephalon", "the shortcut ${hotkey.fallback} was refused", e);
    }
  }

  /// Brings the bar forward with the keyboard, as the shortcut asks.
  Future<void> raise() async => _cephalon.window.focusBar();

  /// Has the user see the bar, for something they have to answer.
  Future<void> reveal() async =>
      _quietly("show the bar", _cephalon.window.reveal);

  /// Lets go of it all, done once [driver] has been closed. The shortcut goes
  /// first, so nothing raises the bar while the rest lets go.
  Future<void> release(Future<void> Function() driver) async {
    _released = true;
    final Cephalon(:host, :window, :hotkey) = _cephalon;
    if (_presses case final presses?) {
      await presses.cancel();
      await _quietly("drop the shortcut", hotkey.unregister);
    }
    await _quietly("stop the driver", driver);
    await _quietly("let go of the keys", host.releaseAll);
    await _quietly("hide the ghost cursor", host.ghost.hide);
    if (_inBar) await _quietly("leave the bar", window.leaveBar);
    await _quietly("end the desktop session", host.end);
  }

  /// One step of letting go, which does not keep the next from running.
  static Future<void> _quietly(
    String what,
    Future<void> Function() step,
  ) async {
    try {
      await step();
    } catch (e) {
      logFailure("cephalon", "could not $what", e);
    }
  }
}
