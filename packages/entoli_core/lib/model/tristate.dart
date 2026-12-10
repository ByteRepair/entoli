import "l10n/translation.dart";

/// A setting with an answer of its own either way, or none: [inherit] defers
/// to whatever the tier above says.
enum Tristate {
  off,
  inherit,
  on;

  Phrase get label => Phrase(
    (tr) => switch (this) {
      Tristate.off => tr.common.off,
      Tristate.inherit => tr.model.inherit,
      Tristate.on => tr.common.on,
    },
  );
}
