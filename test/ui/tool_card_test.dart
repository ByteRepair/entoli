import "package:entoli_core/model/cards/agenda.dart";
import "package:entoli_core/model/cards/countdown.dart";
import "package:entoli_core/model/cards/forecast.dart";
import "package:entoli_core/model/date_words.dart" show shortDate;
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

  Future<void> draw(WidgetTester tester, ToolCard card) {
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

    expect(find.text(shortDate(first)), findsOneWidget);
    expect(find.text(shortDate(DateTime(2030, 3, 2))), findsNothing);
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
}
