import "package:agent_chat/core/l10n/phrases.dart";
import "package:entoli_core/model/l10n/app_language.dart";
import "package:entoli_core/model/l10n/phrases.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:flutter_test/flutter_test.dart";

const _phrases = <Phrase>[
  ...CommonPhrase.values,
  ...TranscriptPhrase.values,
  ...ViewPhrase.values,
  ...ModelPhrase.values,
  ...CatalogPhrase.values,
  ...ShellPhrase.values,
  ...ChatPhrase.values,
  ...SettingsPhrase.values,
  ...ModelsPhrase.values,
  ...DevicesPhrase.values,
  ...LibraryPhrase.values,
];

enum _TestPhrase with Phrase {
  delete("Delete {name}?", greek: "Διαγραφή: {name};"),
  move("Move {name}"),
  chat("{n} chat", greek: "{n} συνομιλία"),
  chats("{n} chats", greek: "{n} συνομιλίες");

  const _TestPhrase(this.english, {this.greek});

  @override
  final String english;
  @override
  final String? greek;
}

Set<String> _placeholders(String words) => {
  for (final match in RegExp(r"\{\w+\}").allMatches(words)) match[0]!,
};

void main() {
  test("every phrase has its Greek", () {
    expect([
      for (final phrase in _phrases)
        if (phrase.greek == null) phrase,
    ], isEmpty);
  });

  test("the Greek fills the placeholders the English has", () {
    expect([
      for (final phrase in _phrases)
        if (phrase.greek case final greek?)
          if ((_placeholders(phrase.english), _placeholders(greek))
              case (final english, final said)
              // One of something may go without its number.
              when !english.containsAll(said) ||
                  !said.containsAll(english.difference({"{n}"})))
            phrase,
    ], isEmpty);
  });

  group("a translation", () {
    const tr = Translation(AppLanguage.greek);

    test("fills values into the phrase", () {
      expect(tr(_TestPhrase.delete, {"name": "x"}), "Διαγραφή: x;");
    });

    test("says a value that is a phrase in its own language", () {
      expect(
        tr(_TestPhrase.delete, {"name": _TestPhrase.chat}),
        "Διαγραφή: {n} συνομιλία;",
      );
    });

    test("leaves a value that looks like a placeholder alone", () {
      expect(tr(_TestPhrase.delete, {"name": "{n}", "n": 1}), "Διαγραφή: {n};");
    });

    test("falls back to the English", () {
      expect(tr(_TestPhrase.move, {"name": "x"}), "Move x");
    });

    test("counts", () {
      expect(tr.count(1, _TestPhrase.chat, _TestPhrase.chats), "1 συνομιλία");
      expect(tr.count(0, _TestPhrase.chat, _TestPhrase.chats), "0 συνομιλίες");
    });
  });

  test("the system's language is the first of the device's the app has", () {
    const system = AppLanguage.system;
    expect(system.resolve(["fr", "el", "en"]), AppLanguage.greek);
    expect(system.resolve(["fr"]), AppLanguage.english);
    expect(AppLanguage.english.resolve(["el"]), AppLanguage.english);
  });
}
