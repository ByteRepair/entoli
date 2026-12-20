import "package:entoli_cephalon/entoli_cephalon.dart" show Cephalon;
import "package:entoli_core/model/log.dart";

import "cephalon_shortcut.dart";

/// How tall the bar is, in logical pixels.
const cephalonBarHeight = 220.0;

/// What a session holds of this desktop: the window as the bar, the shortcut
/// that raises it, and whatever keys, buttons and pictures the driver took.
class CephalonDesktop {
  CephalonDesktop(this._cephalon)
    : _shortcut = CephalonShortcut(
        hotkey: _cephalon.hotkey,
        window: _cephalon.window,
      );

  final Cephalon _cephalon;
  final CephalonShortcut _shortcut;
  bool _inBar = false;

  /// Makes the window the bar and holds the shortcut, giving back what it
  /// took where the session [closed] meanwhile.
  Future<void> take({required bool Function() closed}) async {
    if (_cephalon.window case final window?) {
      await window.enterBar(height: cephalonBarHeight);
      // Stopped meanwhile: the close has gone by without the bar.
      if (closed()) return quietly("leave the bar", window.leaveBar);
      _inBar = true;
    }
    await _shortcut.hold(closed: closed);
  }

  /// Brings the bar forward, for something the user has to answer.
  Future<void> raise() async => _cephalon.window?.focusBar();

  /// The shortcut no longer raises the bar.
  Future<void> dropShortcut() => _shortcut.release();

  /// Lets go of everything else: the keys and buttons, the ghost cursor, the
  /// bar and the desktop session.
  Future<void> release() async {
    final host = _cephalon.host;
    await quietly("let go of the keys", host.releaseAll);
    await quietly("hide the ghost cursor", host.ghost.hide);
    if (_inBar) {
      _inBar = false;
      await quietly("leave the bar", () => _cephalon.window!.leaveBar());
    }
    await quietly("end the desktop session", host.end);
  }
}

/// One step of letting go, which does not keep the next from running.
Future<void> quietly(String what, Future<void> Function() step) async {
  try {
    await step();
  } catch (e) {
    logFailure("cephalon", "could not $what", e);
  }
}
