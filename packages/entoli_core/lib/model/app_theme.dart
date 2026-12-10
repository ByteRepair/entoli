import "l10n/translation.dart";

/// Light, dark, or the system's own choice — "Auto" to the user. Declaration order
/// is the order the settings page offers them in.
///
/// A mirror of material's `ThemeMode` rather than the thing itself: nothing in
/// `domain/` takes a material dependency, and a persisted name should not be
/// pinned to a framework enum's. `view/theme.dart` maps one to the other.
enum AppTheme {
  system,
  light,
  dark;

  Phrase get label => Phrase(
    (tr) => switch (this) {
      system => tr.model.auto,
      light => tr.model.light,
      dark => tr.model.dark,
    },
  );
}
