import "package:flutter/foundation.dart" show SynchronousFuture;
import "package:flutter/widgets.dart";

import "../model/l10n/app_language.dart";
import "../model/l10n/translation.dart";

extension TranslatedContext on BuildContext {
  /// The interface's words here, rebuilding the widget when the language
  /// changes: `Text(context.tr("Settings"))`.
  Translation get tr =>
      Localizations.of<Translation>(this, Translation) ?? Translation.english;
}

/// Puts [translations] under a `MaterialApp`, beside Flutter's own.
class TranslationDelegate extends LocalizationsDelegate<Translation> {
  const TranslationDelegate(this.translations);

  final Translations translations;

  /// What the `MaterialApp` is to say it supports.
  static final locales = [
    for (final language in AppLanguage.translated) Locale(language.code!),
  ];

  @override
  bool isSupported(Locale locale) =>
      AppLanguage.translated.any((l) => l.code == locale.languageCode);

  /// Synchronous, so there is no first frame without words.
  @override
  Future<Translation> load(Locale locale) => SynchronousFuture(
    translations.of(AppLanguage.system.resolve([locale.languageCode])),
  );

  @override
  bool shouldReload(TranslationDelegate old) =>
      old.translations != translations;
}
