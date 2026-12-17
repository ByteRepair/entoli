import "package:entoli_core/agent/text_search.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  List<String> search(String query, List<String> texts) => TextSearch(
    texts,
    (text) => [(text: text, weight: 1)],
  ).closest(query, limit: 10);

  test("words are lowercase and without accents, in any script", () {
    expect(searchWords("Résumé, ΤΙΜΟΛΌΓΙΟΣ a 3.22"), [
      "resume",
      "τιμολογιοσ",
      "22",
    ]);
  });

  test("accents make no difference on either side", () {
    const texts = ["Στέλνει τιμολόγια", "Tailors a résumé", "Keeps notes"];
    expect(search("τιμολογια", texts), ["Στέλνει τιμολόγια"]);
    expect(search("resume", texts), ["Tailors a résumé"]);
    expect(search("résumé", ["a resume", "a note"]), ["a resume"]);
  });

  test("a word finds its other endings, the same word first", () {
    expect(search("invoice", ["sends invoices", "one invoice", "a note"]), [
      "one invoice",
      "sends invoices",
    ]);
    expect(search("translate", ["for translation", "a note"]), [
      "for translation",
    ]);
    expect(search("τιμολόγιο", ["πολλά τιμολόγια", "μια λίστα"]), [
      "πολλά τιμολόγια",
    ]);
  });

  test("a typo finds what was meant", () {
    const texts = ["deploys to kubernetes", "keeps notes"];
    for (final typo in ["kuberntes", "kubenretes", "kubernettes"]) {
      expect(search(typo, texts), ["deploys to kubernetes"], reason: typo);
    }
  });

  test("a word spelled right does not find its lookalikes", () {
    expect(search("house", ["a house", "a horse"]), ["a house"]);
    expect(search("car", ["a cat"]), isEmpty);
  });

  test("a telling word outranks a common one", () {
    expect(
      search("create invoice", [
        "create a game",
        "create a page",
        "create a logo",
        "chase an invoice",
      ]).first,
      "chase an invoice",
    );
  });

  test("a heavier field outranks a lighter one", () {
    final items = [("notes", "about mail"), ("mail", "about notes")];
    expect(
      TextSearch(
        items,
        (item) => [(text: item.$1, weight: 2), (text: item.$2, weight: 1)],
      ).closest("mail", limit: 10),
      [("mail", "about notes"), ("notes", "about mail")],
    );
  });

  test("what matches only the least telling word is left out", () {
    expect(
      search("weekly pipeline review", [
        "a weekly pipeline review",
        "review code",
        "review a design",
        "review a page",
      ]),
      ["a weekly pipeline review"],
    );
  });
}
