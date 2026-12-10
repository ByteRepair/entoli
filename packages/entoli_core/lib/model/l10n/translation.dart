import "app_language.dart";

/// English to another language's words, by the English.
typedef Catalogue = Map<String, String>;

/// The interface's words in one language. The English written in the source
/// is the key, so the code reads as what it shows and a phrase with no
/// translation is shown in English rather than not at all.
class Translation {
  const Translation(this._catalogues);

  static const english = Translation([]);

  final List<Catalogue> _catalogues;

  /// [phrase] in this language, each `{name}` in it filled from [values].
  ///
  ///     tr("Delete {name}?", {"name": chat.title})
  String call(String phrase, [Map<String, Object?> values = const {}]) {
    final said = _find(phrase) ?? phrase;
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

  /// [phrase] where there is one.
  String? maybe(String? phrase) => phrase == null ? null : call(phrase);

  /// The labels of a map of options, each in this language.
  Map<T, String> labels<T>(Map<T, String> english) => {
    for (final MapEntry(:key, :value) in english.entries) key: call(value),
  };

  bool has(String phrase) => _find(phrase) != null;

  String? _find(String phrase) {
    for (final catalogue in _catalogues) {
      if (catalogue[phrase] case final said?) return said;
    }
    return null;
  }

  static final _placeholder = RegExp(r"\{(\w+)\}");
}

/// Every translation a front end has, out of the catalogues of the packages
/// it is made of.
class Translations {
  const Translations(this._catalogues);

  final Map<AppLanguage, List<Catalogue>> _catalogues;

  Translation of(AppLanguage language) =>
      Translation(_catalogues[language] ?? const []);
}
