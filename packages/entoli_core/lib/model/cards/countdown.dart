import "../models.dart" show ToolCard;
import "card_data.dart";

/// A timer the agent set, counting down to when it rings.
class Countdown extends CardData {
  const Countdown({required this.endsAt, required this.length, this.label})
    : super(kindName, schema);

  static const kindName = "entoli.countdown";

  static const schema = 1;

  final DateTime endsAt;

  /// How long it was set for, which the ring of progress is measured by.
  final Duration length;
  final String? label;

  /// How long is left at [now], never below zero.
  Duration leftAt(DateTime now) {
    final left = endsAt.difference(now);
    return left.isNegative ? Duration.zero : left;
  }

  @override
  Map<String, Object?> toJson() => {
    "ends_at": endsAt.toUtc().toIso8601String(),
    "seconds": length.inSeconds,
    "label": ?label,
  };

  static Countdown? from(ToolCard card) => readCard(
    card,
    kindName,
    schema,
    (json) => Countdown(
      endsAt: DateTime.parse(json["ends_at"] as String).toLocal(),
      length: Duration(seconds: json["seconds"] as int),
      label: json["label"] as String?,
    ),
  );
}
