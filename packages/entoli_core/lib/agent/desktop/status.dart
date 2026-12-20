import "dart:collection";

import "command.dart";

/// What came of one command, as the model is told it.
class CommandResult {
  const CommandResult(this.command, this.outcome, [this.detail]);

  final DeskCommand command;
  final Outcome outcome;

  /// Why it was skipped, failed or blocked, or what it found.
  final String? detail;

  String get report =>
      "#${command.id} ${command.line} -> ${outcome.name}"
      "${detail == null ? "" : " ($detail)"}";
}

enum Outcome { done, skipped, failed, blocked, cancelled }

/// The status block every picture comes with, and the commands it confirms.
class DeskStatus {
  static const _kept = 10;
  final _confirmed = ListQueue<(DeskCommand, Duration)>();

  /// [command] ran, at [at] on the monotonic clock.
  void confirm(DeskCommand command, Duration at) {
    _confirmed.add((command, at));
    while (_confirmed.length > _kept) {
      _confirmed.removeFirst();
    }
  }

  String block({
    required DateTime now,
    required Duration monotonic,
    required Duration? frame,
    required Duration? roundTrip,
    required Iterable<String> held,
  }) => [
    "Date: ${_date(now)}",
    "Time: ${_two(now.hour)}:${_two(now.minute)}:${_two(now.second)}",
    "Monotonic time: ${_seconds(monotonic)}",
    "Frame time: ${frame == null ? "none" : _seconds(frame)}",
    "Round-trip time: ${roundTrip == null ? "none" : _seconds(roundTrip)}",
    "Held modifiers: ${held.isEmpty ? "none" : held.join(", ")}",
    "Confirmed commands:",
    if (_confirmed.isEmpty) "none",
    for (final (command, at) in _confirmed)
      "#${command.id} ${_seconds(at)} ${command.line}",
  ].join("\n");

  static String _two(int n) => "$n".padLeft(2, "0");

  static String _date(DateTime d) =>
      "${d.year}-${_two(d.month)}-${_two(d.day)} "
      "(${_weekdays[d.weekday - 1]})";

  static String _seconds(Duration d) =>
      (d.inMicroseconds / Duration.microsecondsPerSecond).toStringAsFixed(2);

  static const _weekdays = [
    "Monday",
    "Tuesday",
    "Wednesday",
    "Thursday",
    "Friday",
    "Saturday",
    "Sunday",
  ];
}
