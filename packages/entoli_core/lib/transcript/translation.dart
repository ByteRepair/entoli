import "package:flutter_riverpod/flutter_riverpod.dart";

import "../model/l10n/translation.dart";
import "reader.dart" show SettingReader;

/// The interface's language for what has no `BuildContext`; a widget reads
/// `context.tr`. English until a front end binds it.
final translationProvider = Provider<Translation>((ref) => Translation.english);

extension TranslatingReader on SettingReader {
  Translation get tr => watch(translationProvider);
}
