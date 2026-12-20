import "dart:collection";

import "package:entoli_core/model/cephalon/desktop_host.dart" show ActPath;
import "package:entoli_core/model/date_words.dart" show wireDate;

import "command/command.dart";

enum Outcome { done, skipped, failed, denied }

/// What came of one command.
class CommandResult {
  const CommandResult({
    required this.command,
    required this.outcome,
    this.path,
    this.detail = "",
  });

  final CephalonCommand command;
  final Outcome outcome;

  /// How its input reached the desktop, where any did.
  final ActPath? path;

  /// Why it was skipped, failed or denied, in a few words for the model.
  final String detail;

  int get id => command.id;

  /// The outcome as the chat and the model are told it.
  String get summary => [
    // Whether the app heeded what it was sent cannot be told from here.
    outcome == Outcome.done && path == ActPath.targeted ? "sent" : outcome.name,
    if (path != null) "via ${path!.name}",
    if (detail.isNotEmpty) "($detail)",
  ].join(" ");

  /// One line for the model.
  String get report => "#$id ${command.line} -> $summary";
}

/// The text sent with each picture: when it is, what Cephalon holds, where
/// its cursor is, and what came of the last commands.
class CephalonStatusBlock {
  static const keep = 10;
  final _recent = ListQueue<CommandResult>();

  Iterable<CommandResult> get recent => _recent;

  void record(CommandResult result) {
    _recent.add(result);
    while (_recent.length > keep) {
      _recent.removeFirst();
    }
  }

  String block({
    required DateTime now,
    required Duration monotonic,
    required Iterable<String> held,
    required ({int x, int y})? cursor,
  }) {
    String two(int n) => "$n".padLeft(2, "0");
    return [
      "Date: ${wireDate(now)} (${_weekdays[now.weekday - 1]})",
      "Time: ${two(now.hour)}:${two(now.minute)}:${two(now.second)}",
      "Monotonic: ${_seconds(monotonic)}",
      "Held: ${held.isEmpty ? "nothing" : held.join(", ")}",
      "Cursor: ${cursor == null ? "not placed" : "${cursor.x},${cursor.y}"}",
      if (_recent.isEmpty)
        "Recent commands: none"
      else ...[
        "Recent commands:",
        for (final result in _recent) result.report,
      ],
    ].join("\n");
  }

  static String _seconds(Duration d) =>
      (d.inMicroseconds / Duration.microsecondsPerSecond).toStringAsFixed(1);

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
