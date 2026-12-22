import "package:flutter/foundation.dart" show SynchronousFuture;
import "package:flutter/widgets.dart";

import "../model/l10n/translation.dart";

extension TranslatedContext on BuildContext {
  /// The interface's words here, rebuilding the widget when the language
  /// changes.
  Translations get tr =>
      Localizations.of<Translations>(this, Translations) ?? englishWords;
}

class TranslationDelegate extends LocalizationsDelegate<Translations> {
  const TranslationDelegate();

  static final locales = [
    for (final language in AppLanguage.translated) Locale(language.code!),
  ];

  @override
  bool isSupported(Locale locale) =>
      AppLanguage.translated.any((l) => l.code == locale.languageCode);

  /// Synchronous, so there is no first frame without words.
  @override
  Future<Translations> load(Locale locale) => SynchronousFuture(
    AppLanguage.system.resolve([locale.languageCode]).translations,
  );

  @override
  bool shouldReload(TranslationDelegate old) => false;
}
