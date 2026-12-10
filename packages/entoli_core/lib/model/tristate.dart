import "l10n/translation.dart";

/// A setting with an answer of its own either way, or none: [inherit] defers
/// to whatever the tier above says.
enum Tristate {
  off,
  inherit,
  on;

  factory Tristate.of(bool? answer) => switch (answer) {
    null => inherit,
    true => on,
    false => off,
  };

  /// Null is [inherit].
  bool? get answer => switch (this) {
    off => false,
    inherit => null,
    on => true,
  };

  Phrase get label => Phrase(
    (tr) => switch (this) {
      off => tr.common.off,
      inherit => tr.model.inherit,
      on => tr.common.on,
    },
  );
}
