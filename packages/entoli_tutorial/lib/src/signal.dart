/// Something the app does that a step can wait for: the app fires it where it
/// happens, and the step naming it in [TutorialStep.passesOn] unlocks its Next.
class TutorialSignal {
  const TutorialSignal(this.id);

  /// What the step names it by; not shown.
  final String id;
}

/// The steps waiting for a [TutorialSignal]. The guide is one while it is up.
abstract final class TutorialSignals {
  static final _listeners = <void Function(TutorialSignal signal)>[];

  static void addListener(void Function(TutorialSignal signal) listener) =>
      _listeners.add(listener);

  static void removeListener(void Function(TutorialSignal signal) listener) =>
      _listeners.remove(listener);

  /// Tells the guide [signal] has happened.
  static void fire(TutorialSignal signal) {
    for (final listener in List.of(_listeners)) {
      listener(signal);
    }
  }
}
