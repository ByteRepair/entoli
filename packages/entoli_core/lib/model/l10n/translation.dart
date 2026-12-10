import "app_language.dart";

/// English to another language's words, by the English.
typedef Catalogue = Map<String, String>;

/// The interface's words in one language. The English written in the source
/// is the key, so the code reads as what it shows and a phrase with no
/// translation is shown in English rather than not at all.
class Translation {
  const Translation(this.language, this._words);

  static const english = Translation(AppLanguage.english, {});

  final AppLanguage language;
  final Catalogue _words;

  /// [phrase] in this language, each `{name}` in it filled from [values].
  ///
  ///     tr("Delete {name}?", {"name": chat.title})
  String call(String phrase, [Map<String, Object?> values = const {}]) {
    final said = _words[phrase] ?? phrase;
    if (values.isEmpty) return said;
    // One pass, so a value that itself holds a `{name}` is left alone.
    return said.replaceAllMapped(
      _placeholder,
      (match) => "${values[match[1]] ?? match[0]}",
    );
  }

  /// [one] or [other] by [n], which fills `{n}`.
  ///
  ///     tr.count(3, "{n} chat", "{n} chats")
  String count(
    int n,
    String one,
    String other, [
    Map<String, Object?> values = const {},
  ]) => call(n == 1 ? one : other, {"n": n, ...values});

  bool has(String phrase) => _words.containsKey(phrase);

  static final _placeholder = RegExp(r"\{(\w+)\}");
}

/// Every translation a front end has, out of the catalogues of the packages
/// it is made of.
class Translations {
  const Translations(this._catalogues);

  final Map<AppLanguage, List<Catalogue>> _catalogues;

  Translation of(AppLanguage language) => Translation(language, {
    for (final catalogue in _catalogues[language] ?? const <Catalogue>[])
      ...catalogue,
  });
}
