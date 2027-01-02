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

  test("reads a button and the event it sends", () {
    final layout = CardLayout.parse("""
<card>
  <button on="next">Next</button>
  <list each="sizes" as="size">
    <button on="pick" value="{size.id}">{size.name}</button>
  </list>
</card>""");

    final next = layout.root.children.first as LayoutButton;
    expect(next.on, "next");
    expect(layout.missingFrom({}), ["sizes"]);
  });

  test("reads lines, a spacer and a picked button", () {
    final layout = CardLayout.parse("""
<card>
  <row>
    <text style="label" lines="2">{name}</text>
    <spacer/>
    <button on="view" value="a" selected="!show_b">A</button>
  </row>
</card>""");

    final [text, spacer, button] = layout.root.children.single.children;
    expect((text as LayoutText).lines, 2);
    expect(text.role, TextRole.label);
    expect(spacer, isA<LayoutSpacer>());
    final selected = (button as LayoutButton).selected!;
    expect(selected.path, ["show_b"]);
    expect(Scope(const {}).holds(selected), isTrue);
    expect(Scope(const {"show_b": true}).holds(selected), isFalse);
    // An unpicked button's field is absent, not missing.
    expect(layout.missingFrom({"name": "x"}), isEmpty);
  });

  group("refuses", () {
    void refuses(String xml, String problem) =>
        expect(CardLayout.problemsOf(xml), contains(contains(problem)));

    test(
      "lines that are not a whole number from 1",
      () => refuses('<card><text lines="0">x</text></card>', "lines="),
    );

    test("a root that is not a card", () => refuses("<row/>", "not <card>"));
    test(
      "an unknown element",
      () => refuses("<card><video/></card>", "<video>"),
    );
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
      () => refuses("<card>hello</card>", "put words in a <text>"),
    );
    test(
      "a list with no item name",
      () => refuses('<card><list each="xs"/></card>', 'needs "as"'),
    );
    test("XML that is not well-formed", () => refuses("<card>", "XML"));
    test("an empty if", () {
      refuses('<card><text if="">a</text></card>', 'if="" names no field');
    });
    test("an empty each or as", () {
      final problems = CardLayout.problemsOf(
        '<card><list each="" as=""><text>a</text></list></card>',
      );
      expect(problems, contains(contains('each="" names no field')));
      expect(problems, contains(contains('as="" names no field')));
    });
    test(
      "a button with no event",
      () => refuses("<card><button>Go</button></card>", 'needs "on"'),
    );
    test(
      "an event that is not a name",
      () => refuses('<card><button on="go now">Go</button></card>', "event"),
    );
    test(
      "an element that holds nothing holding something",
      () => refuses(
        "<card><rule><text>x</text></rule></card>",
        "<rule> holds nothing",
      ),
    );
    test(
      "words holding an element",
      () => refuses(
        "<card><text>a <rule/></text></card>",
        "holds words, not elements",
      ),
    );
    test(
      "a field name with braces where one is named outright",
      () => refuses(
        '<card><text if="{x}">a</text></card>',
        '"{x}" is not a field name',
      ),
    );
    test(
      "and says where",
      () => refuses(
        '<card><list each="xs" as="x"><row><video/></row></list></card>',
        "unknown element <video> (in card > list > row)",
      ),
    );

    test("and says every problem at once", () {
      expect(
        CardLayout.problemsOf(
          '<card><video/><text style="huge">a</text></card>',
        ),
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

  group("the text grammar", () {
    String fill(String text, [Map<String, dynamic> data = const {}]) =>
        Template.parse(text).fill(Scope(data));

    String refusal(String text) {
      try {
        Template.parse(text);
      } on TemplateError catch (e) {
        return e.problem;
      }
      fail("\"$text\" parsed");
    }

    test("reads fields, filters and the space around them", () {
      expect(
        fill("{ a.b | number }!", {
          "a": {"b": 1200},
        }),
        "1,200!",
      );
    });

    test("reads a doubled brace as a brace", () {
      expect(fill("{{x}} is {x}", {"x": 1}), "{x} is 1");
    });

    test("refuses a stray brace anywhere, saying where", () {
      expect(refusal("a { b {c}"), contains('"{" at column 3'));
      expect(refusal("{c} b }"), contains('"}" at column 7'));
    });

    test("refuses a field that is not a name", () {
      expect(refusal("{a b}"), contains('"{" at column 1'));
      expect(refusal("{1st}"), contains('"{" at column 1'));
    });

    test("refuses a filter the app does not have", () {
      expect(refusal("{at|ago}"), contains('unknown filter "ago"'));
    });
  });

  group("an img", () {
    test("reads a literal and a templated src", () {
      final layout = CardLayout.parse(
        '<card><img src="logo.png" alt="Logo"/><img src="{chart}"/></card>',
      );
      final [logo, chart] = layout.root.children.cast<LayoutImage>();
      expect(logo.src.bindings, isEmpty);
      expect(chart.src.bindings.single.path, ["chart"]);
    });

    for (final (xml, problem) in [
      ("<img/>", '<img> needs "src"'),
      ('<img src="/etc/logo.png"/>', "not a path inside the skill"),
      ('<img src="../../logo.png"/>', "not a path inside the skill"),
      ('<img src="a.png">x</img>', "<img> holds nothing"),
    ]) {
      test("refuses $xml", () {
        expect(
          CardLayout.problemsOf("<card>$xml</card>"),
          contains(contains(problem)),
        );
      });
    }

    test("a src may reach the skill's root, not past it", () {
      expect(CardLayout.problemsOf('<card><img src="../a.png"/></card>'), []);
    });

    test("the sources a card draws, filled in from its data", () {
      final layout = CardLayout.parse("""
<card>
  <img src="logo.png"/>
  <img if="chart" src="{chart}"/>
  <img if="!chart" src="empty.png"/>
  <list each="shots" as="s"><img src="{s.path}"/></list>
  <img src="logo.png"/>
</card>""");
      expect(
        layout.imageSources({
          "chart": "out/chart.png",
          "shots": [
            {"path": "a.gif"},
            {"path": "b.gif"},
          ],
        }),
        ["logo.png", "out/chart.png", "a.gif", "b.gif"],
      );
    });
  });

  group("an svg", () {
    const sun = '<svg viewBox="0 0 10 10"><circle cx="5" cy="5" r="4"/></svg>';

    test("is kept whole, ready to draw", () {
      final svg = CardLayout.parse("<card>$sun</card>").root.children.single;

      final markup = (svg as LayoutSvg).fill(Scope({}));
      expect(markup, contains("<circle"));
      expect(markup, contains('xmlns="http://www.w3.org/2000/svg"'));
    });

    test("may hold a picture of its own as data", () {
      expect(
        CardLayout.problemsOf(
          '<card><svg><image href="data:image/png;base64,AA=="/></svg></card>',
        ),
        isEmpty,
      );
    });

    group("refuses", () {
      void refuses(String xml, String problem) =>
          expect(CardLayout.problemsOf(xml), contains(contains(problem)));

      test(
        "a script",
        () => refuses("<card><svg><script>x</script></svg></card>", "<script>"),
      );
      test(
        "a link out of itself",
        () => refuses(
          '<card><svg><image href="https://example.com/a.png"/></svg></card>',
          "links to nothing outside itself",
        ),
      );
      test(
        "a src no file was read in for",
        () => refuses('<card><svg src="gone.svg"/></card>', '"gone.svg"'),
      );
      test(
        "a field in an href",
        () => refuses(
          '<card><svg><use href="{target}"/></svg></card>',
          "href holds no {field}",
        ),
      );
      test(
        "a field in a style",
        () => refuses(
          '<card><svg><rect style="fill: {c}"/></svg></card>',
          "style holds no {field}",
        ),
      );
      test(
        "CSS that reaches outside",
        () => refuses(
          "<card><svg><style>.a { fill: url('https://x.test/a') }</style>"
              "</svg></card>",
          "https://x.test/a",
        ),
      );
      test(
        "a url() out of itself in any attribute",
        () => refuses(
          "<card><svg><rect fill=\"url('https://x.test/p')\"/></svg></card>",
          "https://x.test/p",
        ),
      );
      test("one too large", () {
        final big = "<card><svg>${"<g/>" * (maxSvgLength ~/ 4)}</svg></card>";
        refuses(big, "KB a card's drawing may be");
      });
    });

    LayoutSvg drawingIn(String xml) =>
        CardLayout.parse("<card>$xml</card>").root.children.single as LayoutSvg;

    test("fills in fields in its attributes and its words", () {
      final svg = drawingIn(
        '<svg><rect fill="{c.hex}"/><text>{c.name}</text></svg>',
      );

      final markup = svg.fill(
        Scope({
          "c": {"hex": "#4a6fa5", "name": "Steel Blue"},
        }),
      );

      expect(markup, contains('fill="#4a6fa5"'));
      expect(markup, contains(">Steel Blue</text>"));
      expect(svg.bindings.map((b) => b.path.join(".")), ["c.hex", "c.name"]);
    });

    test("escapes what it fills in, so data adds no markup", () {
      final markup = drawingIn(
        '<svg><rect fill="{c}"/></svg>',
      ).fill(Scope({"c": '"/><script/><rect x="'}));

      expect(markup, isNot(contains("<script")));
      expect(markup, contains("&quot;"));
    });

    test("blanks a value filled in with a url()", () {
      final markup = drawingIn(
        '<svg><rect fill="{c}"/></svg>',
      ).fill(Scope({"c": "URL(https://x.test/p)"}));

      expect(markup, contains('fill=""'));
    });

    test("leaves the braces of its CSS alone", () {
      expect(
        CardLayout.problemsOf(
          "<card><svg><style>.a { fill: red }</style></svg></card>",
        ),
        isEmpty,
      );
    });

    test("is among what a card needs of its data", () {
      final layout = CardLayout.parse(
        '<card><svg><rect fill="{accent}"/></svg></card>',
      );

      expect(layout.missingFrom({}), ["accent"]);
    });

    test("named by src is read in, keeping its `if`", () {
      final xml = inlineSvgFiles(
        '<card><svg src="sun.svg" if="sunny"/></card>',
        (src) => src == "sun.svg" ? sun : null,
      );

      final svg = CardLayout.parse(xml).root.children.single as LayoutSvg;
      expect(svg.fill(Scope({})), contains("<circle"));
      expect(svg.when!.path, ["sunny"]);
    });
  });
}
