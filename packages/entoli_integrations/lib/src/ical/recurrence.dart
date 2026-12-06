/// An RRULE's occurrences. Evolution's D-Bus interface hands a repeating
/// event over once, as its rule, and leaves expanding it to the client
/// library this app does not link; this is that expansion for the rules
/// calendars write: a frequency of a day or more, an interval, a count or an
/// end, and the weekdays, month days and months. A rule naming anything
/// else is refused, and the event is listed once, as repeating.
class RecurrenceRule {
  RecurrenceRule._({
    required this.frequency,
    required this.interval,
    this.count,
    this.until,
    this.byDay = const [],
    this.byMonthDay = const [],
    this.byMonth = const [],
  });

  final Frequency frequency;
  final int interval;
  final int? count;

  /// The last wall time an occurrence may start at, in the event's frame.
  final DateTime? until;

  /// Weekdays (1 Monday to 7 Sunday), each with an ordinal in the month or
  /// year where one is given: `2TU`, `-1FR`.
  final List<({int? ordinal, int weekday})> byDay;
  final List<int> byMonthDay;
  final List<int> byMonth;

  static const _weekdays = ["MO", "TU", "WE", "TH", "FR", "SA", "SU"];
  static const _understood = {
    "FREQ",
    "INTERVAL",
    "COUNT",
    "UNTIL",
    "BYDAY",
    "BYMONTHDAY",
    "BYMONTH",
    "WKST",
  };

  /// The rule [text] says, with [untilWall] its UNTIL already in the
  /// event's wall frame; null for one this does not expand.
  static RecurrenceRule? tryParse(
    String text, {
    DateTime? Function(String until)? untilWall,
  }) {
    final parts = <String, String>{};
    for (final part in text.split(";")) {
      final eq = part.indexOf("=");
      if (eq > 0) {
        parts[part.substring(0, eq).toUpperCase()] = part.substring(eq + 1);
      }
    }
    if (!parts.keys.every(_understood.contains)) return null;
    final frequency = switch (parts["FREQ"]) {
      "DAILY" => Frequency.daily,
      "WEEKLY" => Frequency.weekly,
      "MONTHLY" => Frequency.monthly,
      "YEARLY" => Frequency.yearly,
      _ => null,
    };
    if (frequency == null) return null;
    final byDay = <({int? ordinal, int weekday})>[];
    for (final day
        in (parts["BYDAY"] ?? "").split(",").where((d) => d.isNotEmpty)) {
      final match = RegExp(
        r"^([-+]?\d+)?(MO|TU|WE|TH|FR|SA|SU)$",
      ).firstMatch(day);
      if (match == null) return null;
      byDay.add((
        ordinal: match.group(1) == null ? null : int.parse(match.group(1)!),
        weekday: _weekdays.indexOf(match.group(2)!) + 1,
      ));
    }
    List<int> numbers(String key) => [
      for (final n in (parts[key] ?? "").split(",").where((n) => n.isNotEmpty))
        int.parse(n),
    ];
    final until = parts["UNTIL"];
    return RecurrenceRule._(
      frequency: frequency,
      interval: int.tryParse(parts["INTERVAL"] ?? "") ?? 1,
      count: int.tryParse(parts["COUNT"] ?? ""),
      until: until == null ? null : untilWall?.call(until),
      byDay: byDay,
      byMonthDay: numbers("BYMONTHDAY"),
      byMonth: numbers("BYMONTH"),
    );
  }

  /// The occurrences from [start], in order, [start] the first; endless
  /// unless the rule ends, so the caller takes what it needs.
  Iterable<DateTime> occurrences(DateTime start) sync* {
    var produced = 0;
    // A rule can name days no period has (the 31st of every month in a
    // short year's February run): the periods are bounded, not the hits.
    for (var period = 0; period < 100000; period++) {
      for (final day in _daysOf(start, period)) {
        final at = DateTime.utc(
          day.year,
          day.month,
          day.day,
          start.hour,
          start.minute,
          start.second,
        );
        if (at.isBefore(start)) continue;
        if (until != null && at.isAfter(until!)) return;
        yield at;
        produced++;
        if (count != null && produced >= count!) return;
      }
    }
  }

  /// The days of the [period]th period after the one [start] is in.
  List<DateTime> _daysOf(DateTime start, int period) {
    final step = period * interval;
    final List<DateTime> days;
    switch (frequency) {
      case Frequency.daily:
        final day = DateTime.utc(start.year, start.month, start.day + step);
        days = [day];
      case Frequency.weekly:
        final monday = DateTime.utc(
          start.year,
          start.month,
          start.day - (start.weekday - 1) + 7 * step,
        );
        final weekdays = byDay.isEmpty
            ? [start.weekday]
            : byDay.map((d) => d.weekday).toList();
        days = [
          for (final weekday in weekdays..sort())
            DateTime.utc(monday.year, monday.month, monday.day + weekday - 1),
        ];
      case Frequency.monthly:
        final month = DateTime.utc(start.year, start.month + step);
        days = _inMonth(month.year, month.month, start);
      case Frequency.yearly:
        final year = start.year + step;
        final months = byMonth.isEmpty ? [start.month] : byMonth;
        days = [
          for (final month in months)
            if (byDay.isEmpty && byMonthDay.isEmpty)
              ?_day(year, month, start.day)
            else
              ..._inMonth(year, month, start),
        ];
    }
    return days.where(_keeps).toList()..sort();
  }

  /// Whether a day a period named passes the parts that only narrow it:
  /// the months, where the frequency is finer than a year, and a daily
  /// rule's weekdays.
  bool _keeps(DateTime day) {
    if (frequency != Frequency.yearly &&
        byMonth.isNotEmpty &&
        !byMonth.contains(day.month)) {
      return false;
    }
    return frequency != Frequency.daily ||
        byDay.isEmpty ||
        byDay.any((d) => d.weekday == day.weekday);
  }

  /// The days of one month a monthly rule names.
  List<DateTime> _inMonth(int year, int month, DateTime start) {
    final length = DateTime.utc(year, month + 1, 0).day;
    if (byDay.isNotEmpty) {
      return [
        for (final rule in byDay)
          ..._weekdaysIn(year, month, length, rule.weekday, rule.ordinal),
      ];
    }
    if (byMonthDay.isNotEmpty) {
      return [
        for (final n in byMonthDay)
          ?_day(year, month, n < 0 ? length + n + 1 : n),
      ];
    }
    return [?_day(year, month, start.day)];
  }

  static List<DateTime> _weekdaysIn(
    int year,
    int month,
    int length,
    int weekday,
    int? ordinal,
  ) {
    final first = DateTime.utc(year, month).weekday;
    final all = [
      for (var day = 1 + (weekday - first + 7) % 7; day <= length; day += 7)
        DateTime.utc(year, month, day),
    ];
    if (ordinal == null) return all;
    final index = ordinal > 0 ? ordinal - 1 : all.length + ordinal;
    return index >= 0 && index < all.length ? [all[index]] : const [];
  }

  /// [day] of the month, or null where the month is shorter.
  static DateTime? _day(int year, int month, int day) {
    if (day < 1 || day > DateTime.utc(year, month + 1, 0).day) return null;
    return DateTime.utc(year, month, day);
  }
}

/// How often a rule's period comes round.
enum Frequency { daily, weekly, monthly, yearly }
