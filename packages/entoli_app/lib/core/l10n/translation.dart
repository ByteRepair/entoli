import "package:entoli_core/model/l10n/translation.dart";

import "translations.g.dart";

/// The app's words in each language, read from `l10n/<code>.csv`.
final _translations = translationsOf<AppTranslationLocale, AppTranslations>(
  AppTranslationLocale.values,
);

/// The app's words, read beside the core's: `tr.common.save` is the core's
/// and `tr.settings.general` the app's.
extension AppTranslated on Translations {
  AppTranslations get _app => _translations[$meta.locale.languageCode]!;

  AppTranslations$shell$en get shell => _app.shell;
  AppTranslations$chat$en get chat => _app.chat;
  AppTranslations$settings$en get settings => _app.settings;
  AppTranslations$models$en get models => _app.models;
  AppTranslations$devices$en get devices => _app.devices;
  AppTranslations$library$en get library => _app.library;
  AppTranslations$mcp$en get mcp => _app.mcp;
  AppTranslations$tutorial$en get tutorial => _app.tutorial;
}
