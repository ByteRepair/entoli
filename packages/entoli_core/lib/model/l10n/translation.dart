import "app_language.dart";
import "phrase.dart";

/// The interface's words in one language.
class Translation {
  const Translation(this.language);

  static const english = Translation(AppLanguage.english);

  final AppLanguage language;

  /// [phrase] in this language, each `{name}` in it filled from [values],
  /// where a value may be a phrase itself.
  ///
  ///     tr(CommonPhrase.deleteName, {"name": chat.title})
  String call(Phrase phrase, [Map<String, Object?> values = const {}]) {
    final said = phrase.said(language);
    if (values.isEmpty) return said;
    // One pass, so a value that itself holds a `{name}` is left alone.
    return said.replaceAllMapped(
      _placeholder,
      (match) => switch (values[match[1]]) {
        null => match[0]!,
        final Phrase value => value.said(language),
        final value => "$value",
      },
    );
  }

  /// [one] or [other] by [n], which fills `{n}`.
  String count(
    int n,
    Phrase one,
    Phrase other, [
    Map<String, Object?> values = const {},
  ]) => call(n == 1 ? one : other, {"n": n, ...values});

  /// [phrase] where there is one.
  String? maybe(Phrase? phrase) => phrase == null ? null : call(phrase);

  /// The labels of a map of options, each in this language.
  Map<T, String> labels<T>(Map<T, Phrase> phrases) => {
    for (final MapEntry(:key, :value) in phrases.entries) key: call(value),
  };

  static final _placeholder = RegExp(r"\{(\w+)\}");
}
