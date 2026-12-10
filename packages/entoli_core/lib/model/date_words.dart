import "l10n/phrases.dart";
import "l10n/translation.dart";

/// How a moment is worded where a user reads it — the settings row, the
/// editor's buttons, the tools' answers. One home, because a wording change
/// is one edit and the three readers cannot drift; [describeFire] takes
/// [now] rather than reading the clock, so a test's own idea of today
/// steers it the way everything else date-shaped here is steered.
const _weekdays = [
  ModelPhrase.mon,
  ModelPhrase.tue,
  ModelPhrase.wed,
  ModelPhrase.thu,
  ModelPhrase.fri,
  ModelPhrase.sat,
  ModelPhrase.sun,
];

/// The months' three-letter English names, January first.
const shortMonths = [
  ModelPhrase.jan,
  ModelPhrase.feb,
  ModelPhrase.mar,
  ModelPhrase.apr,
  ModelPhrase.may,
  ModelPhrase.jun,
  ModelPhrase.jul,
  ModelPhrase.aug,
  ModelPhrase.sep,
  ModelPhrase.oct,
  ModelPhrase.nov,
  ModelPhrase.dec,
];

/// A moment relative to [now]: today and tomorrow by name, then the date.
String describeFire(DateTime at, DateTime now, Translation tr) =>
    "${dayWord(at, now, tr)} ${timeOfDay(at, tr)}";

/// [at]'s day relative to [now]: "Today", "Tomorrow", then the date.
String dayWord(DateTime at, DateTime now, Translation tr) {
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(at.year, at.month, at.day);
  // Whole days, round()ed: both are local midnights and the hours between
  // them sit a whole day off by one hour per DST boundary crossed, which
  // truncation would word as today (a 23-hour day before spring-forward).
  return switch ((day.difference(today).inHours / 24).round()) {
    0 => tr(ModelPhrase.today),
    1 => tr(ModelPhrase.tomorrow),
    _ => shortDate(at, tr),
  };
}

/// The date alone, weekday first: "Mon 3 Jan".
String shortDate(DateTime at, Translation tr) =>
    "${shortWeekday(at, tr)} ${at.day} ${tr(shortMonths[at.month - 1])}";

/// The weekday alone: "Mon".
String shortWeekday(DateTime at, Translation tr) =>
    tr(_weekdays[at.weekday - 1]);

/// [date] as a calendar date, for what has no time of day: "2026-12-07".
String wireDate(DateTime date) => date.toIso8601String().split("T").first;

/// The time alone, twelve-hour: "9:00 AM".
String timeOfDay(DateTime at, Translation tr) {
  final hour = at.hour % 12 == 0 ? 12 : at.hour % 12;
  final minute = at.minute.toString().padLeft(2, "0");
  return "$hour:$minute ${at.hour < 12 ? tr(ModelPhrase.am) : tr(ModelPhrase.pm)}";
}
