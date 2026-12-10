import "app_language.dart";
import "translations.g.dart";

export "app_language.dart";
export "translations.g.dart" show Translations;

/// The core's words in each language, read from `l10n/<code>.csv`.
final _translations = translationsOf<TranslationLocale, Translations>(
  TranslationLocale.values,
);

/// What each of a package's [locales] says, by its language's code.
Map<String, T> translationsOf<
  E extends BaseAppLocale<E, T>,
  T extends BaseTranslations<E, T>
>(List<E> locales) => {
  for (final locale in locales)
    locale.languageCode: locale.buildSync(
      cardinalResolver: _pluralsOf(locale.languageCode),
    ),
};

/// How a language slang has no plural rule for counts; null for one it has.
PluralResolver? _pluralsOf(String code) => switch (code) {
  "el" => PluralResolvers.cardinal("en"),
  _ => null,
};

extension TranslatedLanguage on AppLanguage {
  /// What the core says in this language.
  Translations get translations => _translations[resolve(const []).code]!;
}

/// What is said in English whatever the language: to the model, the log and
/// the paired devices.
final englishWords = AppLanguage.english.translations;

/// Words kept to be drawn later, in whichever language that is: an enum's
/// label, a menu item's title.
///
///     Phrase((tr) => tr.common.settings)
abstract class Phrase {
  const Phrase.fixed();

  factory Phrase(String Function(Translations tr) words) = _Translated;

  String said(Translations tr);

  String get english => said(englishWords);

  /// By its English: what makes one is a closure, equal only to itself.
  @override
  bool operator ==(Object other) => other is Phrase && other.english == english;

  @override
  int get hashCode => english.hashCode;

  @override
  String toString() => english;
}

class _Translated extends Phrase {
  _Translated(this._words) : super.fixed();

  final String Function(Translations tr) _words;

  @override
  String said(Translations tr) => _words(tr);
}

/// Words that are the same in every language where a [Phrase] is wanted: a
/// name, an error's own text.
class Verbatim extends Phrase {
  const Verbatim(this.words) : super.fixed();

  final String words;

  @override
  String said(Translations tr) => words;
}

extension SaidLabels<T> on Map<T, Phrase> {
  /// The labels of a map of options, each in [tr]'s language.
  Map<T, String> said(Translations tr) => {
    for (final MapEntry(:key, :value) in entries) key: value.said(tr),
  };
}
