/// The language the interface is in: the system's, or one of those it is
/// translated to. Declaration order is the order the settings page offers
/// them in. A new one is an entry here and a CSV in each `l10n/`.
enum AppLanguage {
  system(null, null),
  english("English", "en"),
  greek("Ελληνικά", "el");

  const AppLanguage(this.label, this.code);

  /// As the settings page names it: a language in its own words, so that it
  /// is readable to whoever is looking for it. Null for [system].
  final String? label;

  /// Its ISO 639 code; null for [system], which is not a language itself.
  final String? code;

  /// Every language there is a translation for.
  static final translated = [
    for (final language in values)
      if (language != system) language,
  ];

  /// The language itself: what this is, or for [system] the first of
  /// [deviceCodes], the device's languages by preference, that the app has.
  AppLanguage resolve(Iterable<String> deviceCodes) {
    if (this != system) return this;
    for (final code in deviceCodes) {
      for (final language in translated) {
        if (language.code == code) return language;
      }
    }
    return english;
  }
}
