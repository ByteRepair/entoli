import "l10n/phrases.dart";

/// A setting with an answer of its own either way, or none: [inherit] defers
/// to whatever the tier above says.
enum Tristate {
  off(CommonPhrase.off),
  inherit(ModelPhrase.inherit),
  on(CommonPhrase.on);

  const Tristate(this.label);

  final Phrase label;
}
