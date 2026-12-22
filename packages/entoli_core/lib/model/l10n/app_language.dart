/// The language the interface is in; declaration order is the order the
/// settings page offers them, and a new one is an entry here and a CSV in each
/// `l10n/`.
enum AppLanguage {
  system(null, null),
  english("English", "en"),
  greek("Ελληνικά", "el");

  const AppLanguage(this.label, this.code);

  /// A language in its own words, so it is readable to whoever is looking for
  /// it; null for [system].
  final String? label;

  /// Its ISO 639 code; null for [system], which is not a language itself.
  final String? code;

  static final translated = [
    for (final language in values)
      if (language != system) language,
  ];

  /// The language itself: for [system] the first of [deviceCodes] the app has,
  /// or English.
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
