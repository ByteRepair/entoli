import "l10n/translation.dart";

/// How a moment is worded where a user reads it — the settings row, the
/// editor's buttons, the tools' answers. One home, because a wording change
/// is one edit and the three readers cannot drift; [describeFire] takes
/// [now] rather than reading the clock, so a test's own idea of today
/// steers it the way everything else date-shaped here is steered.
/// A moment relative to [now]: today and tomorrow by name, then the date.
String describeFire(DateTime at, DateTime now, Translations tr) =>
    "${dayWord(at, now, tr)} ${timeOfDay(at, tr)}";

/// When a message was sent, worded for a conversation that may be read on
/// another day or year: the time alone today, then the date, with the year
/// once it is no longer this one. There is no "Tomorrow" here — the moment
/// has passed, and a future one is a clock that has gone astray.
String messageTime(DateTime at, DateTime now, Translations tr) {
  final time = timeOfDay(at, tr);
  if (at.year == now.year && at.month == now.month && at.day == now.day) {
    return time;
  }
  final date = shortDate(at, tr);
  final dated = at.year == now.year ? date : "$date ${at.year}";
  return "$dated $time";
}

/// [at]'s day relative to [now]: "Today", "Tomorrow", then the date.
String dayWord(DateTime at, DateTime now, Translations tr) {
  return switch (_daysBetween(at, now)) {
    0 => tr.model.today,
    1 => tr.model.tomorrow,
    _ => shortDate(at, tr),
  };
}

/// Whole days from [now]'s local date to [at]'s, rounded: both are local
/// midnights and the hours between them sit a whole day off by one hour per
/// DST boundary crossed, which truncation would word as today (a 23-hour day
/// before spring-forward).
int _daysBetween(DateTime at, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(at.year, at.month, at.day);
  return (day.difference(today).inHours / 24).round();
}

/// The date alone, weekday first: "Mon 3 Jan".
String shortDate(DateTime at, Translations tr) =>
    "${shortWeekday(at, tr)} ${at.day} ${_shortMonth(at, tr)}";

/// The weekday alone: "Mon".
String shortWeekday(DateTime at, Translations tr) => [
  tr.model.mon,
  tr.model.tue,
  tr.model.wed,
  tr.model.thu,
  tr.model.fri,
  tr.model.sat,
  tr.model.sun,
][at.weekday - 1];

String _shortMonth(DateTime at, Translations tr) => [
  tr.model.jan,
  tr.model.feb,
  tr.model.mar,
  tr.model.apr,
  tr.model.may,
  tr.model.jun,
  tr.model.jul,
  tr.model.aug,
  tr.model.sep,
  tr.model.oct,
  tr.model.nov,
  tr.model.dec,
][at.month - 1];

/// [date] as a calendar date, for what has no time of day: "2026-12-07".
String wireDate(DateTime date) => date.toIso8601String().split("T").first;

/// The time alone, twelve-hour: "9:00 AM".
String timeOfDay(DateTime at, Translations tr) {
  final hour = at.hour % 12 == 0 ? 12 : at.hour % 12;
  final minute = at.minute.toString().padLeft(2, "0");
  return "$hour:$minute ${at.hour < 12 ? tr.model.am : tr.model.pm}";
}
