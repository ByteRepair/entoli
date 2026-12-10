import "dart:ui" show Locale, PlatformDispatcher;

import "package:entoli_core/model/l10n/app_language.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/transcript/translation.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../providers.dart";

/// The device's languages by preference.
class DeviceLanguages extends Notifier<List<String>> {
  @override
  List<String> build() => _codes(PlatformDispatcher.instance.locales);

  void changed(List<Locale> locales) => state = _codes(locales);

  static List<String> _codes(List<Locale> locales) => [
    for (final locale in locales) locale.languageCode,
  ];
}

final deviceLanguagesProvider = NotifierProvider<DeviceLanguages, List<String>>(
  DeviceLanguages.new,
);

/// The language the app is in: the one picked in Settings, or the device's.
final languageProvider = Provider<AppLanguage>(
  (ref) => ref
      .watch(appSettingsProvider.select((s) => s.language))
      .resolve(ref.watch(deviceLanguagesProvider)),
);

/// The core's [translationProvider], in the app's language.
final appTranslationOverride = translationProvider.overrideWith(
  (ref) => Translation(ref.watch(languageProvider)),
);
