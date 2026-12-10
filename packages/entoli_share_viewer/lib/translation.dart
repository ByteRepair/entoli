import "package:entoli_core/model/l10n/translation.dart";

import "translations.g.dart";

/// The viewer's words in each language, read from `l10n/<code>.csv`.
final _translations =
    translationsOf<ViewerTranslationLocale, ViewerTranslations>(
      ViewerTranslationLocale.values,
    );

/// The viewer's words, read beside the core's.
extension ViewerTranslated on Translations {
  ViewerTranslations$viewer$en get viewer =>
      _translations[$meta.locale.languageCode]!.viewer;
}
