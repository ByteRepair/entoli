import "app_language.dart";

/// Something the interface says, in each of its languages: what an enum of
/// them mixes in. One with no words in a language is said in English.
mixin Phrase {
  String get english;
  String? get greek => null;

  String said(AppLanguage language) => switch (language) {
    AppLanguage.greek => greek ?? english,
    AppLanguage.system || AppLanguage.english => english,
  };

  @override
  String toString() => english;
}

/// Words that are the same in every language where a [Phrase] is wanted: a
/// name, an error's own text.
class Verbatim with Phrase {
  const Verbatim(this.english);

  @override
  final String english;

  @override
  bool operator ==(Object other) =>
      other is Verbatim && other.english == english;

  @override
  int get hashCode => english.hashCode;
}
