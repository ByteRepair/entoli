import "dart:async";

import "package:entoli_app/core/l10n/translation.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  final english = AppLanguage.english.translations;
  final greek = AppLanguage.greek.translations;

  test("every language has the core's words and the app's", () {
    for (final language in AppLanguage.values) {
      expect(language.translations.common.save, isNotEmpty);
      expect(language.translations.shell.newChat, isNotEmpty);
    }
    expect(greek.common.save, isNot(english.common.save));
    expect(greek.shell.newChat, isNot(english.shell.newChat));
  });

  test("words a language lacks are said in English", () {
    expect(greek.shell.backUp, english.shell.backUp);
  });

  test("every language has a plural rule", () {
    final logged = <String>[];
    runZoned(
      () {
        for (final language in AppLanguage.translated) {
          expect(language.translations.model.nDaysAgo(n: 2), contains("2"));
        }
      },
      zoneSpecification: ZoneSpecification(
        print: (_, _, _, line) => logged.add(line),
      ),
    );
    expect(logged, isEmpty);
  });

  test("a phrase is said in the language it is drawn in", () {
    final phrase = Phrase((tr) => tr.common.save);
    expect(phrase.said(greek), greek.common.save);
    expect(phrase.english, "Save");
    expect(phrase, Phrase((tr) => tr.common.save));
    expect(const Verbatim("x").said(greek), "x");
  });

  test("the system's language is the first of the device's the app has", () {
    const system = AppLanguage.system;
    expect(system.resolve(["fr", "el", "en"]), AppLanguage.greek);
    expect(system.resolve(["fr"]), AppLanguage.english);
    expect(AppLanguage.english.resolve(["el"]), AppLanguage.english);
  });
}
