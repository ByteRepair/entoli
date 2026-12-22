import "package:entoli_core/model/l10n/translation.dart";

import "translations.g.dart";

/// The viewer's words in each language, read from `l10n/<code>.csv`.
final _translations =
    translationsOf<ViewerTranslationLocale, ViewerTranslations>(
      ViewerTranslationLocale.values,
    );

extension ViewerTranslated on Translations {
  ViewerTranslations$viewer$en get viewer =>
      _translations[$meta.locale.languageCode]!.viewer;
}
