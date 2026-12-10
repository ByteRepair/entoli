import "package:agent_chat/app/app_items.dart";
import "package:agent_chat/app/l10n/greek/greek.dart";
import "package:agent_chat/app/l10n/translations.dart";
import "package:entoli_core/model/l10n/app_language.dart";
import "package:entoli_core/model/l10n/greek/greek.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:flutter_test/flutter_test.dart";

import "workspace_packages.dart";

/// A run of adjacent string literals, as the formatter leaves one.
const _literals = r'((?:"(?:[^"\\\n]|\\.)*"\s*)+)';

final _comment = RegExp(r"^\s*//.*$", multiLine: true);

/// Every phrase the sources hand a `Translation` as a literal, and the file
/// it is in. One that comes out of a constant is not seen here.
Map<String, String> _phrases() {
  const tr = r"(?:\b_?tr(?:\(\))?|translationProvider\))";
  final calls = [
    RegExp("$tr\\(\\s*$_literals"),
    RegExp("$tr\\.count\\(\\s*[^,]+,\\s*$_literals"),
    RegExp("$tr\\.count\\(\\s*[^,]+,\\s*$_literals,\\s*$_literals"),
    // What a running reply says of itself, translated where it is drawn.
    RegExp("(?:\\brunningLabel =>|\\bStatusEvent\\(|\\bstatus:)\\s*$_literals"),
  ];
  return {
    for (final dir in ["lib", coreLib])
      for (final file in dartSources(dir))
        if (file.readAsStringSync().replaceAll(_comment, "") case final text)
          for (final call in calls)
            for (final match in call.allMatches(text))
              _unquoted(match.group(match.groupCount)!): file.path,
  };
}

String _unquoted(String literals) => RegExp(r'"((?:[^"\\\n]|\\.)*)"')
    .allMatches(literals)
    .map((m) => m.group(1)!)
    .join()
    .replaceAll(r"\n", "\n")
    .replaceAllMapped(RegExp(r"\\(.)"), (m) => m.group(1)!);

Set<String> _placeholders(String phrase) => {
  for (final match in RegExp(r"\{\w+\}").allMatches(phrase)) match[0]!,
};

void main() {
  final phrases = _phrases();

  for (final language in AppLanguage.translated) {
    if (language == AppLanguage.english) continue;
    final translation = appTranslations.of(language);

    group(language.name, () {
      test("says every phrase in the sources", () {
        final missing = {
          for (final MapEntry(key: phrase, value: file) in phrases.entries)
            if (!translation.has(phrase)) phrase: file,
        };
        expect(missing, isEmpty);
      });

      test("says every item of the menus", () {
        final titles = [
          for (final item in appItems) item.title,
          for (final menu in appMenus)
            if (menu.title != "Entoli") menu.title,
        ];
        expect([
          for (final title in titles)
            if (!translation.has(title)) title,
        ], isEmpty);
      });

      test("fills the placeholders the English has", () {
        final wrong = {
          for (final phrase in phrases.keys)
            if (_placeholders(translation(phrase)) case final said
                when !_placeholders(phrase).containsAll(said) ||
                    !said.containsAll(
                      _placeholders(phrase).difference({"{n}"}),
                    ))
              phrase: translation(phrase),
        };
        expect(wrong, isEmpty);
      });
    });
  }

  group("a translation", () {
    const tr = Translation([
      {
        "Delete {name}?": "Διαγραφή: {name};",
        "{n} chat": "{n} συνομιλία",
        "{n} chats": "{n} συνομιλίες",
      },
    ]);

    test("fills values into the translated phrase", () {
      expect(tr("Delete {name}?", {"name": "x"}), "Διαγραφή: x;");
    });

    test("leaves a value that looks like a placeholder alone", () {
      expect(tr("Delete {name}?", {"name": "{n}", "n": 1}), "Διαγραφή: {n};");
    });

    test("falls back to the English", () {
      expect(tr("Move {name}", {"name": "x"}), "Move x");
    });

    test("counts", () {
      expect(tr.count(1, "{n} chat", "{n} chats"), "1 συνομιλία");
      expect(tr.count(0, "{n} chat", "{n} chats"), "0 συνομιλίες");
    });
  });

  test("the app repeats nothing the core says", () {
    expect(appGreek.keys.toSet().intersection(coreGreek.keys.toSet()), isEmpty);
  });

  test("the system's language is the first of the device's the app has", () {
    const system = AppLanguage.system;
    expect(system.resolve(["fr", "el", "en"]), AppLanguage.greek);
    expect(system.resolve(["fr"]), AppLanguage.english);
    expect(AppLanguage.english.resolve(["el"]), AppLanguage.english);
  });
}
