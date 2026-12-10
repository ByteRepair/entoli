import "package:flutter_riverpod/flutter_riverpod.dart";

import "../model/l10n/translation.dart";
import "reader.dart" show SettingReader;

/// The interface's language for what has no `BuildContext`; a widget reads
/// `context.tr`. English until a front end binds it.
final translationProvider = Provider<Translations>(
  (ref) => AppLanguage.english.translations,
);

extension TranslatingReader on SettingReader {
  Translations get tr => watch(translationProvider);
}
