import "package:entoli_core/model/cards/card_preview.dart";
import "package:entoli_core/model/cards/layout.dart";
import "package:entoli_core/model/cards/skill_card.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  group("a layout's sample data", () {
    test("fills every field it reads, its lists with two items", () {
      final layout = CardLayout.parse("""
<card>
  <text>{place} at {wind.speed}</text>
  <text if="alert">Alert</text>
  <list each="days" as="day">
    <text>{day.name}</text>
  </list>
  <list each="tags" as="tag">
    <text>{tag}</text>
  </list>
</card>""");

      expect(layout.sampleData(), {
        "place": "AAAAA",
        "wind": {"speed": "AAAAA"},
        "alert": "AAAAA",
        "days": [
          {"name": "AAAAA"},
          {"name": "AAAAA"},
        ],
        "tags": ["AAAAA", "AAAAA"],
      });
    });
  });

  group("a card's preview", () {
    const card = SkillCard("<card><text>Page {page}</text></card>");

    test("takes the metadata's data where it gives a JSON object", () {
      final [preview] = CardPreview.of(
        {"pager": card},
        {"card-pager": '{"page": 3}'},
      );

      expect(preview.data, {"page": 3});
      expect(preview.sample, isFalse);
      expect(preview.problem, isNull);
    });

    test("is placeholder text where the metadata gives nothing", () {
      final [preview] = CardPreview.of({"pager": card}, const {});

      expect(preview.data, {"page": "AAAAA"});
      expect(preview.sample, isTrue);
      expect(preview.problem, isNull);
    });

    test("says so where the metadata's data is not a JSON object", () {
      final [preview] = CardPreview.of(
        {"pager": card},
        {"card-pager": "[1, 2"},
      );

      expect(preview.sample, isTrue);
      expect(preview.problem, contains("card-pager"));
    });
  });
}
