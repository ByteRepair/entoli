import "package:entoli_core/model/cards/agenda.dart";
import "package:entoli_core/model/cards/countdown.dart";
import "package:entoli_core/model/cards/forecast.dart";
import "package:entoli_core/model/date_words.dart" show shortDate;
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/transcript/activities/weather.dart";
import "package:entoli_core/transcript/activity.dart";
import "package:entoli_core/view/chat/cards/card_frame.dart";
import "package:entoli_core/view/chat/cards/card_node_view.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_svg/flutter_svg.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  final forecast = Forecast(
    place: "Athens, Greece",
    unit: TemperatureUnit.celsius,
    now: const CurrentWeather(
      temperature: 14.2,
      feelsLike: 12,
      sky: Sky.rain,
      wind: 12,
      humidity: 70,
    ),
    days: [
      DayWeather(date: DateTime(2026, 12, 7), high: 16, low: 9, sky: Sky.rain),
    ],
  );

  Future<void> draw(
    WidgetTester tester,
    ToolCard card, {
    Map<String, dynamic>? state,
    CardWrite? write,
  }) {
    const activity = WeatherActivity();
    const run = Run(chatId: "c", callId: "w1");
    final node = CardNode(
      activity,
      run,
      label: LabelNode(
        activity,
        run,
        glyph: TranscriptGlyph.weather,
        text: "the label",
      ),
      card: card,
      state: state,
      write: write,
    );
    return tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: CardNodeView(node, label: const Text("the label")),
          ),
        ),
      ),
    );
  }

  testWidgets("a card is drawn under its call's label", (tester) async {
    await draw(tester, forecast.card);

    expect(find.text("the label"), findsOneWidget);
    expect(find.text("Athens, Greece"), findsOneWidget);
    expect(find.text("14°"), findsOneWidget);
  });

  testWidgets("a card no renderer knows leaves the label alone", (
    tester,
  ) async {
    await draw(
      tester,
      const ToolCard(kind: "someone.else", data: {"place": "Athens"}),
    );

    expect(find.text("the label"), findsOneWidget);
    expect(find.text("Athens"), findsNothing);
  });

  testWidgets("a timer that has rung says it is done", (tester) async {
    final countdown = Countdown(
      endsAt: DateTime.now().subtract(const Duration(minutes: 1)),
      length: const Duration(minutes: 5),
      label: "Tea",
    );
    await draw(tester, countdown.card);

    expect(find.text("Tea"), findsOneWidget);
    expect(find.text("Done"), findsOneWidget);
  });

  testWidgets("an event begun before the days asked about is listed under "
      "the first of them", (tester) async {
    final first = DateTime(2030, 3, 4);
    final agenda = Agenda(
      firstDay: first,
      events: [
        AgendaEvent(
          title: "Conference",
          start: DateTime(2030, 3, 2),
          end: DateTime(2030, 3, 6),
          allDay: true,
        ),
        AgendaEvent(
          title: "Standup",
          start: DateTime(2030, 3, 4, 9),
          end: DateTime(2030, 3, 4, 9, 15),
        ),
      ],
    );
    await draw(tester, agenda.card);

    expect(
      find.text(shortDate(first, AppLanguage.english.translations)),
      findsOneWidget,
    );
    expect(
      find.text(
        shortDate(DateTime(2030, 3, 2), AppLanguage.english.translations),
      ),
      findsNothing,
    );
    expect(find.text("Conference"), findsOneWidget);
  });

  group("a skill's card", () {
    ToolCard skillCard(String layout, Map<String, dynamic> data) =>
        ToolCard(kind: "skill.notes.list", data: data, layout: layout);

    testWidgets("is drawn from the layout it carries", (tester) async {
      await draw(
        tester,
        skillCard(
          """
<card>
  <text style="title">{title}</text>
  <text if="subtitle">{subtitle}</text>
  <fold after="2">
    <list each="items" as="item"><text>{item.name}</text></list>
  </fold>
</card>""",
          {
            "title": "Groceries",
            "items": [
              {"name": "eggs"},
              {"name": "milk"},
              {"name": "bread"},
            ],
          },
        ),
      );

      expect(find.text("Groceries"), findsOneWidget);
      expect(find.text("milk"), findsOneWidget);
      expect(find.text("bread"), findsNothing);

      await tester.tap(find.text("Show 1 more"));
      await tester.pump();

      expect(find.text("bread"), findsOneWidget);
    });

    testWidgets("eases to a new height rather than jumping", (tester) async {
      await draw(
        tester,
        skillCard(
          """
<card>
  <fold after="1">
    <list each="items" as="item"><text>{item}</text></list>
  </fold>
</card>""",
          {
            "items": ["eggs", "milk", "bread", "rice", "tea"],
          },
        ),
      );
      double height() => tester.getSize(find.byType(CardFrame)).height;
      final shut = height();

      await tester.tap(find.text("Show 4 more"));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final midway = height();
      await tester.pumpAndSettle();

      expect(midway, greaterThan(shut));
      expect(midway, lessThan(height()));
    });

    testWidgets("shares a row's width between what it holds", (tester) async {
      final long = "a long note that wraps " * 8;
      await draw(
        tester,
        skillCard(
          """
<card>
  <row><text>Done</text><progress value="0.4"/></row>
  <row>
    <icon name="info"/>
    <column><text>{note}</text><link href="https://x.test">{note}</link></column>
  </row>
</card>""",
          {"note": long},
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(find.text(long), findsNWidgets(2));
    });

    testWidgets("fits a spacer's row inside another, and a long button", (
      tester,
    ) async {
      final long = "a long label that has to shrink " * 4;
      await draw(
        tester,
        skillCard(
          """
<card>
  <row>
    <text>{label}</text>
    <spacer/>
    <row><text>b</text><spacer/><text>{label}</text></row>
  </row>
  <row><text>{label}</text><button on="go">{label}</button></row>
</card>""",
          {"label": long},
        ),
      );

      expect(tester.takeException(), isNull);
    });

    testWidgets("draws its svg", (tester) async {
      await draw(
        tester,
        skillCard(
          '<card><svg viewBox="0 0 10 10"><rect width="10" height="10"/></svg></card>',
          {},
        ),
      );

      expect(find.byType(SvgPicture), findsOneWidget);
    });

    testWidgets("whose layout does not parse leaves the label alone", (
      tester,
    ) async {
      await draw(tester, skillCard("<card><img/></card>", {}));

      expect(find.text("the label"), findsOneWidget);
      expect(find.byType(CardFrame), findsNothing);
    });
  });

  group("a dynamic card", () {
    const pager = """
<card>
  <text>Page {page}</text>
  <button on="next">Next</button>
</card>""";
    const turnPage =
        "function update(data, event) return { page = data.page + 1 } end";
    ToolCard dynamicCard(
      String layout,
      String script,
      Map<String, dynamic> data,
    ) => ToolCard(
      kind: "book.pager",
      data: data,
      layout: layout,
      script: script,
    );

    testWidgets("moves by its script when a button is pressed", (tester) async {
      final written = <Map<String, dynamic>?>[];
      await draw(
        tester,
        dynamicCard(pager, turnPage, {"page": 1}),
        write: (state) async => written.add(state),
      );

      await tester.tap(find.text("Next"));

      expect(written, [
        {"page": 2},
      ]);
    });

    testWidgets("builds a second press on the first before it is written "
        "back, as on a mirror", (tester) async {
      final written = <Map<String, dynamic>?>[];
      await draw(
        tester,
        dynamicCard(pager, turnPage, {"page": 1}),
        write: (state) async => written.add(state),
      );

      await tester.tap(find.text("Next"));
      await tester.pump();
      await tester.tap(find.text("Next"));

      expect(written, [
        {"page": 2},
        {"page": 3},
      ]);
    });

    testWidgets("sends the value its button fills in", (tester) async {
      final written = <Map<String, dynamic>?>[];
      await draw(
        tester,
        dynamicCard(
          """
<card>
  <list each="sizes" as="size">
    <button on="pick" value="{size.id}">{size.name}</button>
  </list>
</card>""",
          "function update(data, event) return { picked = event.value } end",
          {
            "sizes": [
              {"id": "s", "name": "Small"},
              {"id": "l", "name": "Large"},
            ],
          },
        ),
        write: (state) async => written.add(state),
      );

      await tester.tap(find.text("Large"));

      expect(written, [
        {"picked": "l"},
      ]);
    });

    testWidgets("draws the state it was moved to, and resets to its own "
        "data", (tester) async {
      final written = <Map<String, dynamic>?>[];
      await draw(
        tester,
        dynamicCard(pager, turnPage, {"page": 1}),
        state: {"page": 3},
        write: (state) async => written.add(state),
      );
      expect(find.text("Page 3"), findsOneWidget);

      await tester.tap(find.byTooltip("Reset"));

      expect(written, [null]);
    });

    testWidgets("moves in memory where nothing can write its state, and "
        "resets to what was saved", (tester) async {
      await draw(
        tester,
        dynamicCard(pager, turnPage, {"page": 1}),
        state: {"page": 3},
      );

      await tester.tap(find.text("Next"));
      await tester.pump();
      expect(find.text("Page 4"), findsOneWidget);

      await tester.tap(find.byTooltip("Reset"));
      await tester.pump();
      expect(find.text("Page 1"), findsOneWidget);
    });

    testWidgets("with no script yet says its button is not hooked up", (
      tester,
    ) async {
      await draw(
        tester,
        ToolCard(kind: "book.pager", data: const {"page": 1}, layout: pager),
      );

      await tester.tap(find.text("Next"));
      await tester.pump();

      expect(
        find.text("This button isn't hooked up to anything"),
        findsOneWidget,
      );
      expect(find.byTooltip("Reset"), findsNothing);
      // The notice's timer.
      await tester.pumpAndSettle(const Duration(seconds: 10));
    });

    testWidgets("whose script fails stays where it was", (tester) async {
      final written = <Map<String, dynamic>?>[];
      await draw(
        tester,
        dynamicCard(pager, "function update(data, event) return 1 end", {
          "page": 1,
        }),
        write: (state) async => written.add(state),
      );

      await tester.tap(find.text("Next"));

      expect(written, isEmpty);
      expect(find.text("Page 1"), findsOneWidget);
    });
  });
}
