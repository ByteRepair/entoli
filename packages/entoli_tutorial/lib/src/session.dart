import "package:flutter/foundation.dart";
import "package:flutter/scheduler.dart";

/// Whether a tutorial is running, for the app's global keybindings to stand
/// down while one is. The guide is an overlay entry above the page, but the
/// app's own shortcut handler listens to the hardware keyboard outside the
/// focus tree.
abstract final class TutorialSession {
  static int _depth = 0;
  static final _active = ValueNotifier<bool>(false);

  /// True while any tutorial is on screen.
  static bool get active => _depth > 0;

  /// Whether a tutorial is on screen, for widgets that should follow it.
  static ValueListenable<bool> get activeListenable => _active;

  static void enter() {
    _depth++;
    if (_depth == 1) _publish();
  }

  static void leave() {
    if (_depth == 0) return;
    _depth--;
    if (_depth == 0) _publish();
  }

  /// A guide mounts and unmounts inside the frame that builds the overlay, so
  /// a follower told now would be asking to rebuild mid-build; it hears once
  /// the frame is over.
  static void _publish() {
    final scheduler = SchedulerBinding.instance;
    if (scheduler.schedulerPhase == SchedulerPhase.persistentCallbacks ||
        scheduler.schedulerPhase == SchedulerPhase.midFrameMicrotasks) {
      scheduler.addPostFrameCallback((_) => _active.value = _depth > 0);
    } else {
      _active.value = _depth > 0;
    }
  }
}
