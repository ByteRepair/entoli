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

    test(
      "reads lists from 1 and gives them back as lists, an empty table as fields",
      () {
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
            "none": <String, Object?>{},
          },
        );
      },
    );

    test("must return a table of fields", () {
      final script = CardScript.parse(
        "function update(data, event) return 1 end",
      );

      expect(() => script.update({}, on: "x"), throwsA(isA<CardScriptError>()));
    });

    test("is stopped where it runs too long", () {
      final script = CardScript.parse(
        "function update(data, event) while true do end end",
      );

      expect(() => script.update({}, on: "x"), throwsA(isA<CardScriptError>()));
    });

    test("is stopped where it recurses without end", () {
      final script = CardScript.parse(
        "function update(data, event) return update(data, event) end",
      );

      expect(() => script.update({}, on: "x"), throwsA(isA<CardScriptError>()));
    });

    test("takes update assigned as a function", () {
      final script = CardScript.parse(
        "update = function(data, event) return { page = 2 } end",
      );

      expect(script.update({}, on: "next"), {"page": 2});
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
