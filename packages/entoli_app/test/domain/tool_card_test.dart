import "package:entoli_core/model/cards/agenda.dart";
import "package:entoli_core/model/cards/countdown.dart";
import "package:entoli_core/model/cards/forecast.dart";
import "package:entoli_core/model/cards/search_results.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/web_search.dart";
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
      DayWeather(
        date: DateTime(2026, 12, 7),
        high: 16,
        low: 9,
        sky: Sky.showers,
        rainChance: 80,
      ),
    ],
  );

  group("a card read back from the log", () {
    test("is the forecast it was written from", () {
      final read = Forecast.from(ToolCard.fromJson(forecast.card.toJson()))!;
      expect(read.place, "Athens, Greece");
      expect(read.now.sky, Sky.rain);
      expect(read.days.single.date, DateTime(2026, 12, 7));
      expect(read.days.single.rainChance, 80);
    });

    test("is the agenda it was written from", () {
      final agenda = Agenda(
        firstDay: DateTime(2026, 12, 7),
        events: [
          AgendaEvent(
            title: "Standup",
            start: DateTime(2026, 12, 7, 9),
            end: DateTime(2026, 12, 7, 9, 15),
            location: "Room 2",
          ),
        ],
        more: 3,
      );
      final event = (agenda.card.data["events"] as List).single as Map;
      expect(event["start"], endsWith("Z"), reason: "a timed event is UTC");
      final read = Agenda.from(agenda.card)!;
      expect(read.events.single.start, DateTime(2026, 12, 7, 9));
      expect(read.events.single.location, "Room 2");
      expect(read.more, 3);
    });

    test("is the countdown it was written from, in local time", () {
      final endsAt = DateTime(2026, 12, 7, 9, 30);
      final countdown = Countdown(
        endsAt: endsAt,
        length: const Duration(minutes: 5),
        label: "Tea",
      );
      final read = Countdown.from(countdown.card)!;
      expect(read.endsAt, endsAt);
      expect(
        read.leftAt(endsAt.subtract(const Duration(minutes: 2))),
        const Duration(minutes: 2),
      );
      expect(
        read.leftAt(endsAt.add(const Duration(minutes: 1))),
        Duration.zero,
      );
    });

    test("is the search it was written from", () {
      const results = SearchResults(
        query: "dart",
        hits: [SearchHit(title: "Dart", url: "https://dart.dev")],
      );
      final read = SearchResults.from(results.card)!;
      expect(read.query, "dart");
      expect(read.hits.single.url, "https://dart.dev");
    });
  });

  group("a card falls back to the call's label", () {
    test("where it is another kind", () {
      expect(Agenda.from(forecast.card), isNull);
    });

    test("where a newer build wrote a version this one does not know", () {
      expect(Forecast.from(forecast.card.copyWith(version: 2)), isNull);
    });

    test("where its data is not the shape the kind expects", () {
      final card = forecast.card;
      expect(Forecast.from(card.copyWith(data: {"place": 3})), isNull);
      expect(
        Forecast.from(
          card.copyWith(
            data: {
              ...card.data,
              "now": {...card.data["now"] as Map, "sky": "hail"},
            },
          ),
        ),
        isNull,
      );
    });
  });
}
