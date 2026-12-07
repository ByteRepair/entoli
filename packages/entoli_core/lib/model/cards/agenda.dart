import "../models.dart" show ToolCard;
import "../date_words.dart" show wireDate;
import "card_data.dart";

/// The events a calendar read found, as a day-by-day agenda.
class Agenda extends CardData {
  const Agenda({required this.firstDay, required this.events, this.more = 0})
    : super(kindName, schema);

  static const kindName = "entoli.agenda";

  static const schema = 1;

  /// The first day asked about: an event begun before it is listed under it.
  final DateTime firstDay;

  /// In the order they start.
  final List<AgendaEvent> events;

  /// How many more the read found than the card holds.
  final int more;

  @override
  Map<String, Object?> toJson() => {
    "first_day": wireDate(firstDay),
    "events": [for (final event in events) event.toJson()],
    if (more > 0) "more": more,
  };

  static Agenda? from(ToolCard card) => readCard(
    card,
    kindName,
    schema,
    (json) => Agenda(
      firstDay: DateTime.parse(json["first_day"] as String),
      events: [
        for (final event in json["events"] as List)
          AgendaEvent.fromJson(event as Map<String, dynamic>),
      ],
      more: json["more"] as int? ?? 0,
    ),
  );
}

class AgendaEvent {
  const AgendaEvent({
    required this.title,
    required this.start,
    required this.end,
    this.allDay = false,
    this.location,
  });

  final String title;
  final DateTime start;

  /// For an all-day event, the day after its last.
  final DateTime end;
  final bool allDay;
  final String? location;

  /// A timed event in UTC, so a mirror in another zone shows its own time; an
  /// all-day one as its dates, which are the same everywhere.
  Map<String, Object?> toJson() => {
    "title": title,
    "start": allDay ? wireDate(start) : start.toUtc().toIso8601String(),
    "end": allDay ? wireDate(end) : end.toUtc().toIso8601String(),
    if (allDay) "all_day": true,
    "location": ?location,
  };

  factory AgendaEvent.fromJson(Map<String, dynamic> json) => AgendaEvent(
    title: json["title"] as String,
    start: DateTime.parse(json["start"] as String).toLocal(),
    end: DateTime.parse(json["end"] as String).toLocal(),
    allDay: json["all_day"] as bool? ?? false,
    location: json["location"] as String?,
  );
}
