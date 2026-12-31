import "package:flutter/foundation.dart";
import "package:flutter/scheduler.dart";

/// Something drawn over the whole app — a walkthrough, a modal surface — that
/// takes the app's commands, the menu bar and the keyboard while it is up. It
/// sits above the page, but the app's own shortcut handler listens to the
/// hardware keyboard outside the focus tree, so it has to be told.
abstract final class UiHold {
  static int _depth = 0;
  static final _held = ValueNotifier<bool>(false);

  /// True while anything holds the app.
  static bool get held => _depth > 0;

  /// Whether something holds the app, for widgets that should follow it.
  static ValueListenable<bool> get heldListenable => _held;

  static void enter() {
    _depth++;
    if (_depth == 1) _publish();
  }

  static void leave() {
    if (_depth == 0) return;
    _depth--;
    if (_depth == 0) _publish();
  }

  /// What holds the app mounts and unmounts inside the frame that builds the
  /// overlay, so a follower told now would be asking to rebuild mid-build; it
  /// hears once the frame is over.
  static void _publish() {
    final scheduler = SchedulerBinding.instance;
    if (scheduler.schedulerPhase == SchedulerPhase.persistentCallbacks ||
        scheduler.schedulerPhase == SchedulerPhase.midFrameMicrotasks) {
      scheduler.addPostFrameCallback((_) => _held.value = _depth > 0);
    } else {
      _held.value = _depth > 0;
    }
  }
}
