import "package:entoli_core/agent/integrations/calendar/calendar_integration.dart";
import "package:entoli_core/agent/integrations/integration.dart";
import "package:entoli_integrations/src/ical/ical.dart";
import "package:entoli_integrations/src/ical/ical_calendar.dart";
import "package:entoli_integrations/src/ical/recurrence.dart";
import "package:entoli_integrations/src/ical/zoneinfo.dart";
import "package:flutter_test/flutter_test.dart";

/// One calendar's components, answering every query with all of them, and
/// keeping what was written.
class _Book implements IcalBook {
  _Book(List<String> components)
    : _components = components.map(IcalComponent.parse).toList();

  final List<IcalComponent> _components;
  final modified = <(IcalComponent, bool)>[];

  @override
  final source = const IcalSource(uid: "work", name: "Work");

  @override
  bool get writable => true;

  @override
  Future<List<IcalComponent>> events(DateTime from, DateTime to) async =>
      _components;

  @override
  Future<IcalComponent> object(String uid, String rid) async =>
      _components.firstWhere(
        (c) =>
            c["UID"]?.value == uid && (c["RECURRENCE-ID"]?.value ?? "") == rid,
      );

  @override
  Future<void> modify(
    IcalComponent component, {
    required bool occurrence,
  }) async => modified.add((component, occurrence));

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

/// One calendar's store.
class _Store implements IcalBooks {
  _Store(this._calendar);

  final _Book _calendar;

  @override
  Future<List<IcalBook>> books(IcalKind kind) async =>
      kind == IcalKind.calendar ? [_calendar] : const [];

  @override
  Future<IcalBook?> book(IcalKind kind, String uid) async =>
      kind == IcalKind.calendar && uid == _calendar.source.uid
      ? _calendar
      : null;
}

/// The calendar Evolution's and a CalDAV server's share, over [_Store].
class _Calendar extends IcalCalendar with NeedsNoPermission {
  _Calendar(_Book book) : super(_Store(book));
}

DateTime _utc(int y, int m, int d, [int h = 0, int min = 0]) =>
    DateTime.utc(y, m, d, h, min);

void main() {
  group("iCalendar", () {
    test("reads folded lines, quoted parameters and escaped text", () {
      final event = IcalComponent.parse(
        "BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nUID:1\r\n"
        'ATTENDEE;CN="Doe, Jane":mailto:jane@example.com\r\n'
        "SUMMARY:Lunch\\, then a long wal\r\n k\\nby the sea\r\n"
        "END:VEVENT\r\nEND:VCALENDAR\r\n",
      );
      expect(event.name, "VEVENT");
      expect(event["ATTENDEE"]!.params["CN"], "Doe, Jane");
      expect(event["ATTENDEE"]!.value, "mailto:jane@example.com");
      expect(event["SUMMARY"]!.text, "Lunch, then a long walk\nby the sea");
    });

    test("writes back what it does not understand, folded", () {
      final event = IcalComponent.parse(
        "BEGIN:VEVENT\r\nUID:1\r\nX-CUSTOM;X-P=1:kept\r\nEND:VEVENT\r\n",
      )..putText("SUMMARY", "a" * 100);
      final text = event.text;
      expect(text, contains("X-CUSTOM;X-P=1:kept\r\n"));
      expect(text.split("\r\n").every((line) => line.length <= 75), isTrue);
      expect(IcalComponent.parse(text)["SUMMARY"]!.text, "a" * 100);
    });

    test("keeps a time's form: UTC, zoned, or a whole day", () {
      final utc = IcalTime.parse(IcalProperty("DTSTART", "20261205T093000Z"));
      expect(utc.utc, isTrue);
      expect(utc.property("DTSTART").line, "DTSTART:20261205T093000Z");
      final zoned = IcalTime.parse(
        IcalProperty("DTSTART", "20261205T093000", {"TZID": "Europe/Athens"}),
      );
      expect(
        zoned.property("DTSTART").line,
        "DTSTART;TZID=Europe/Athens:20261205T093000",
      );
      final day = IcalTime.parse(
        IcalProperty("DTSTART", "20261205", {"VALUE": "DATE"}),
      );
      expect(day.date, isTrue);
      expect(day.property("DTSTART").line, "DTSTART;VALUE=DATE:20261205");
    });
  });

  group("a recurrence rule", () {
    List<DateTime> first(String rule, DateTime start, int n) =>
        RecurrenceRule.tryParse(rule)!.occurrences(start).take(n).toList();

    test("names the weekdays of every other week", () {
      expect(
        first("FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,WE", _utc(2026, 12, 2, 9), 4),
        [
          _utc(2026, 12, 2, 9),
          _utc(2026, 12, 14, 9),
          _utc(2026, 12, 16, 9),
          _utc(2026, 12, 28, 9),
        ],
      );
    });

    test("names a month's last Friday", () {
      expect(first("FREQ=MONTHLY;BYDAY=-1FR", _utc(2026, 1, 30), 3), [
        _utc(2026, 1, 30),
        _utc(2026, 2, 27),
        _utc(2026, 3, 27),
      ]);
    });

    test("skips a month without the day it names", () {
      expect(first("FREQ=MONTHLY;BYMONTHDAY=31", _utc(2026, 1, 31), 3), [
        _utc(2026, 1, 31),
        _utc(2026, 3, 31),
        _utc(2026, 5, 31),
      ]);
    });

    test("ends at its count or its end", () {
      expect(
        RecurrenceRule.tryParse(
          "FREQ=DAILY;COUNT=3",
        )!.occurrences(_utc(2026, 1, 1)).length,
        3,
      );
      final until = RecurrenceRule.tryParse(
        "FREQ=DAILY;UNTIL=20260103T000000Z",
        untilWall: (_) => _utc(2026, 1, 3),
      )!;
      expect(until.occurrences(_utc(2026, 1, 1)).length, 3);
    });

    test("is not expanded where it says what this does not read", () {
      expect(RecurrenceRule.tryParse("FREQ=HOURLY"), isNull);
      expect(RecurrenceRule.tryParse("FREQ=DAILY;BYSETPOS=1"), isNull);
    });
  });

  group("a time zone", () {
    test("reads its offsets, summer and winter, from the database", () {
      final london = Zone.named("Europe/London")!;
      expect(london.offsetAt(_utc(2026, 1, 15)), Duration.zero);
      expect(london.offsetAt(_utc(2026, 7, 15)), const Duration(hours: 1));
    });

    test("follows its rule past the transitions it lists", () {
      final athens = Zone.named("Europe/Athens")!;
      expect(athens.offsetAt(_utc(2090, 1, 15)), const Duration(hours: 2));
      expect(athens.offsetAt(_utc(2090, 7, 15)), const Duration(hours: 3));
    });

    test("finds the name behind Evolution's prefix", () {
      expect(
        Zone.named("/freeassociation.sourceforge.net/Europe/London"),
        isNotNull,
      );
      expect(Zone.named("Nowhere/Atlantis"), isNull);
    });

    test("turns a wall time into its instant and back", () {
      final athens = Zone.named("Europe/Athens")!;
      final instant = athens.instantOf(_utc(2026, 7, 1, 9));
      expect(instant, _utc(2026, 7, 1, 6));
      expect(athens.wallOf(instant), _utc(2026, 7, 1, 9));
    });
  });

  group("Evolution's calendar", () {
    // Weekly on Mondays at 09:00 UTC from 7 December 2026: the 14th is
    // excluded and the 21st moved to 11:00 and renamed.
    const series =
        "BEGIN:VEVENT\r\nUID:standup\r\nSUMMARY:Standup\r\n"
        "DTSTART:20261207T090000Z\r\nDTEND:20261207T091500Z\r\n"
        "RRULE:FREQ=WEEKLY\r\nEXDATE:20261214T090000Z\r\nEND:VEVENT\r\n";
    const moved =
        "BEGIN:VEVENT\r\nUID:standup\r\nSUMMARY:Standup, late\r\n"
        "RECURRENCE-ID:20261221T090000Z\r\n"
        "DTSTART:20261221T110000Z\r\nDTEND:20261221T111500Z\r\nEND:VEVENT\r\n";

    test("lists each occurrence, less the excluded and the moved", () async {
      final calendar = _Calendar((_Book([series, moved])));
      final events = await calendar.events(
        _utc(2026, 12, 6).toLocal(),
        _utc(2026, 12, 29).toLocal(),
      );
      expect(
        [for (final e in events) (e.title, e.start.toUtc())]
          ..sort((a, b) => a.$2.compareTo(b.$2)),
        [
          ("Standup", _utc(2026, 12, 7, 9)),
          ("Standup, late", _utc(2026, 12, 21, 11)),
          ("Standup", _utc(2026, 12, 28, 9)),
        ],
      );
      expect(events.every((e) => e.repeats), isTrue);
      expect(
        events.first.end.difference(events.first.start),
        const Duration(minutes: 15),
      );
    });

    test(
      "knows an occurrence moved, whatever form its id is written in",
      () async {
        // A London series in winter, whose moved occurrence names the slot it
        // replaced in UTC, as some servers write it.
        const zoned =
            "BEGIN:VEVENT\r\nUID:review\r\nSUMMARY:Review\r\n"
            "DTSTART;TZID=Europe/London:20261207T090000\r\n"
            "DTEND;TZID=Europe/London:20261207T100000\r\n"
            "RRULE:FREQ=WEEKLY;COUNT=3\r\nEND:VEVENT\r\n";
        const movedUtc =
            "BEGIN:VEVENT\r\nUID:review\r\nSUMMARY:Review, moved\r\n"
            "RECURRENCE-ID:20261214T090000Z\r\n"
            "DTSTART:20261215T090000Z\r\nDTEND:20261215T100000Z\r\nEND:VEVENT\r\n";
        final calendar = _Calendar((_Book([zoned, movedUtc])));
        final events = await calendar.events(
          _utc(2026, 12, 6).toLocal(),
          _utc(2026, 12, 29).toLocal(),
        );
        expect([for (final e in events) e.start.toUtc()]..sort(), [
          _utc(2026, 12, 7, 9),
          _utc(2026, 12, 15, 9),
          _utc(2026, 12, 21, 9),
        ]);
      },
    );

    test("changes one occurrence alone, as an object of its own", () async {
      final book = _Book([series]);
      final calendar = _Calendar((book));
      final occurrence = (await calendar.events(
        _utc(2026, 12, 27).toLocal(),
        _utc(2026, 12, 29).toLocal(),
      )).single;
      await calendar.update(
        occurrence.id,
        const EventFields(title: "Standup, short"),
        EventSpan.occurrence,
      );
      final (written, alone) = book.modified.single;
      expect(alone, isTrue);
      expect(written["RECURRENCE-ID"]!.value, "20261228T090000Z");
      expect(written["DTSTART"]!.value, "20261228T090000Z");
      expect(written["RRULE"], isNull);
      expect(written["SUMMARY"]!.text, "Standup, short");
    });
  });
}
