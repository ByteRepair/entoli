import "package:entoli_core/model/l10n/app_language.dart";
import "package:entoli_core/model/l10n/greek/greek.dart";
import "package:entoli_core/model/l10n/translation.dart";

import "greek/greek.dart";

/// The app's translations: the core's catalogues with the app's own on top.
final appTranslations = const Translations({
  AppLanguage.greek: [coreGreek, appGreek],
});
