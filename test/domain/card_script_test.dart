import "package:entoli_core/model/cards/card_script.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  group("a card's script", () {
    test("answers an event with the card's next data", () {
      final script = CardScript.parse("""
function update(data, event)
  return { page = data.page + 1, by = event.name, size = event.value }
end""");

      expect(script.update({"page": 1}, on: "next", value: "l"), {
        "page": 2,
        "by": "next",
        "size": "l",
      });
    });

    test("reads lists from 1 and gives them back as lists", () {
      final script = CardScript.parse("""
function update(data, event)
  return { first = data.items[1], items = data.items, none = {} }
end""");

      expect(
        script.update({
          "items": ["a", "b"],
        }, on: "x"),
        {
          "first": "a",
          "items": ["a", "b"],
          "none": <Object?>[],
        },
      );
    });

    test("must return a table of fields", () {
      final script = CardScript.parse(
        "function update(data, event) return 1 end",
      );

      expect(() => script.update({}, on: "x"), throwsA(isA<CardScriptError>()));
    });

    test("may not grow the data past its limit", () {
      final script = CardScript.parse(
        'function update(data, event) return { s = string.rep("x", 70000) } end',
      );

      expect(
        () => script.update({}, on: "x"),
        throwsA(
          isA<CardScriptError>().having(
            (e) => e.problem,
            "problem",
            contains("KB"),
          ),
        ),
      );
    });

    test("is refused where it defines no update", () {
      expect(CardScript.problemsOf("function step(data) return data end"), [
        contains("update"),
      ]);
      expect(
        CardScript.problemsOf("local function update(d, e) return d end"),
        [contains("update")],
      );
    });

    test("is refused where it does not parse", () {
      expect(CardScript.problemsOf("function update( end"), hasLength(1));
    });
  });
}
