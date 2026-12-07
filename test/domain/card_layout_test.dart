import "package:entoli_core/model/cards/layout.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  const forecast = """
<card>
  <row>
    <icon name="sun"/>
    <text style="title">{now.temperature}°</text>
  </row>
  <rule/>
  <list each="days" as="day">
    <row>
      <text>{day.date|weekday}</text>
      <text style="caption" if="day.high">{day.high}°</text>
    </row>
  </list>
</card>""";

  test("the docs' example parses", () {
    expect(CardLayout.problemsOf(forecast), isEmpty);
  });

  group("refuses", () {
    void refuses(String xml, String problem) =>
        expect(CardLayout.problemsOf(xml), contains(contains(problem)));

    test("a root that is not a card", () => refuses("<row/>", "not <card>"));
    test("an unknown element", () => refuses("<card><img/></card>", "<img>"));
    test(
      "an unknown attribute",
      () => refuses('<card><text color="red">a</text></card>', '"color"'),
    );
    test(
      "an unknown filter",
      () => refuses("<card><text>{at|ago}</text></card>", '"ago"'),
    );
    test(
      "an icon the app does not have",
      () => refuses('<card><icon name="rocket"/></card>', '"rocket"'),
    );
    test(
      "text outside a <text>",
      () => refuses("<card>hello</card>", "put text in a <text>"),
    );
    test(
      "a list with no item name",
      () => refuses('<card><list each="xs"/></card>', 'needs "as"'),
    );
    test("XML that is not well-formed", () => refuses("<card>", "XML"));

    test("and says every problem at once", () {
      expect(
        CardLayout.problemsOf('<card><img/><text style="huge">a</text></card>'),
        hasLength(2),
      );
    });
  });

  test("the fields a card needs, outside an `if` and a list's item", () {
    final layout = CardLayout.parse(forecast);

    expect(layout.missingFrom({"days": []}), ["now"]);
    expect(layout.missingFrom({"now": {}, "days": []}), isEmpty);
  });

  group("filling in", () {
    final now = DateTime(2026, 12, 8, 9);
    String fill(String text, Map<String, dynamic> data) =>
        (CardLayout.parse(
                  "<card><text>$text</text></card>",
                ).root.children.single
                as LayoutText)
            .text
            .fill(Scope(data, now: now));

    test("reaches into objects", () {
      expect(
        fill("{a.b}!", {
          "a": {"b": 3},
        }),
        "3!",
      );
    });

    test("leaves a missing value empty", () {
      expect(fill("[{a.b}]", {}), "[]");
    });

    test("words dates in the device's time zone", () {
      final at = DateTime(2026, 12, 9, 14, 30);
      final data = {"at": at.toUtc().toIso8601String()};

      expect(fill("{at|day} {at|time}", data), "Tomorrow 2:30 PM");
      expect(fill("{at|weekday}", data), "Wed");
    });

    test("groups numbers", () {
      expect(fill("{n|number}", {"n": 1234567.5}), "1,234,567.5");
      expect(fill("{n|number}", {"n": -1200}), "-1,200");
    });
  });

  test("an `if` holds for something present and not empty", () {
    final scope = Scope({"no": false, "blank": " ", "none": [], "yes": 0});
    bool holds(String field) => scope.holds(Binding([field]));

    expect(
      [
        for (final f in ["no", "blank", "none", "gone"]) holds(f),
      ],
      [false, false, false, false],
    );
    expect(holds("yes"), isTrue);
  });
}
