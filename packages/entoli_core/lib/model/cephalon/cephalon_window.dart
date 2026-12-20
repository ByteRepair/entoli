/// The app's own window while Cephalon runs: a borderless bar at the bottom
/// centre of the display, above the Dock or taskbar, always on top and left
/// out of every capture. The model can neither see it nor click it.
abstract interface class CephalonWindow {
  /// Turns the main window into the bar, keeping where it was.
  Future<void> enterBar({required double height});

  /// Puts the window back where and as it was.
  Future<void> leaveBar();

  /// Brings the bar into view where something may cover it. The focus stays
  /// where the system lets it: taking it closes whatever menu or search field
  /// is being acted on.
  Future<void> reveal();

  /// Brings the bar forward with its keyboard focus.
  Future<void> focusBar();
}

/// A system-wide shortcut, which reaches the app whatever is in front.
abstract interface class CephalonHotkey {
  /// Takes [shortcut], written like `ctrl+alt+space`. Throws where the
  /// system refused it.
  Future<void> register(String shortcut);

  Future<void> unregister();

  Stream<void> get activated;

  /// What the shortcut is on this platform with none picked: Control,
  /// Option, Command and Space on a Mac, Control, Alt and Space elsewhere,
  /// none of them bound by default.
  String get fallback;
}
