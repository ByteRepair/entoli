import "../../../model/cards/agenda.dart";
import "../../../model/date_words.dart" show describeFire, shortDate;
import "../../../model/l10n/translation.dart";
import "../../tools/agent_tool.dart";
import "../integration.dart";

final calendarKind = IntegrationKind(
  id: "calendar",
  label: Phrase((tr) => tr.catalog.calendar),
  description: Phrase((tr) => tr.catalog.letsTheAgentReadTheEvents),
);

/// One of the device's calendars.
class Calendar {
  const Calendar({
    required this.id,
    required this.title,
    this.account,
    required this.writable,
  });

  final String id;
  final String title;

  /// The account it syncs with, where it has one: iCloud, Google, an
  /// address.
  final String? account;
  final bool writable;

  Map<String, Object> toJson() => {
    "id": id,
    "title": title,
    "account": ?account,
    "writable": writable,
  };
}

/// One event, or one occurrence of a repeating one: [id] names the
/// occurrence, which is what changing or deleting just it needs.
class CalendarEvent {
  const CalendarEvent({
    required this.id,
    required this.calendarId,
    required this.title,
    required this.start,
    required this.end,
    required this.allDay,
    this.location,
    this.notes,
    this.repeats = false,
  });

  final String id;
  final String calendarId;
  final String title;
  final DateTime start;

  /// For an all-day event, the day after its last.
  final DateTime end;
  final bool allDay;
  final String? location;
  final String? notes;
  final bool repeats;

  bool mentions(String text) {
    final needle = text.toLowerCase();
    return [
      title,
      location,
      notes,
    ].any((field) => field?.toLowerCase().contains(needle) ?? false);
  }

  Map<String, Object> toJson() => {
    "id": id,
    "calendar": calendarId,
    "title": title,
    if (allDay) ...{
      "start": wireDate(start),
      "end": wireDate(end.subtract(const Duration(days: 1))),
      "all_day": true,
    } else ...{
      "start": wireTime(start),
      "end": wireTime(end),
    },
    "location": ?location,
    "notes": ?notes,
    if (repeats) "repeats": true,
  };
}

/// What an event is made with, or what changes of one: a field left null is
/// left as it is.
class EventFields {
  const EventFields({
    this.calendarId,
    this.title,
    this.start,
    this.end,
    this.allDay,
    this.location,
    this.notes,
    this.alertMinutes,
  });

  final String? calendarId;
  final String? title;
  final DateTime? start;

  /// For an all-day event, the day after its last, as [CalendarEvent.end].
  final DateTime? end;
  final bool? allDay;
  final String? location;
  final String? notes;

  /// The alerts, in minutes before the start; an empty list clears them.
  final List<int>? alertMinutes;

  /// These fields for an all-day event, from the dates the model gives: the
  /// start at its day's midnight, and the end, which the model gives as the
  /// last day, at the midnight after it, as the stores keep it.
  EventFields inDays() => EventFields(
    calendarId: calendarId,
    title: title,
    start: switch (start) {
      final s? => DateTime(s.year, s.month, s.day),
      null => null,
    },
    end: switch (end) {
      final e? => DateTime(e.year, e.month, e.day + 1),
      null => null,
    },
    allDay: allDay,
    location: location,
    notes: notes,
    alertMinutes: alertMinutes,
  );
}

/// What a change to a repeating event reaches.
enum EventSpan {
  /// The one occurrence named.
  occurrence,

  /// Every occurrence.
  series,
}

/// The device's calendars, read by the agent and, once the user approves
/// each change, written. Each platform's subclass is its calendar store:
/// EventKit, Android's CalendarContract, Evolution Data Server.
abstract class CalendarIntegration extends Integration {
  @override
  IntegrationKind get kind => calendarKind;

  Future<List<Calendar>> calendars();

  /// The events overlapping [from] to [to], a repeating one once per
  /// occurrence.
  Future<List<CalendarEvent>> events(DateTime from, DateTime to);

  /// The event or occurrence [id] names; throws where there is none.
  Future<CalendarEvent> event(String id);

  /// Makes an event; [fields] names at least its title, start and end.
  Future<CalendarEvent> create(EventFields fields);

  Future<CalendarEvent> update(String id, EventFields fields, EventSpan span);

  Future<void> delete(String id, EventSpan span);

  @override
  List<AgentTool> tools(ToolOffer offer) => [
    CalendarListTool(offer, this),
    CalendarEventsTool(offer, this),
    CalendarSaveTool(offer, this),
    CalendarDeleteTool(offer, this),
  ];
}

class CalendarListTool extends IntegrationReadTool {
  CalendarListTool(super.offer, this.integration);

  @override
  final CalendarIntegration integration;

  @override
  String get name => "calendar_list";

  @override
  String get failure => "The calendars could not be read";

  @override
  String get fragment =>
      "`calendar_events` and the calendar tools for the user's schedule";

  @override
  String get description =>
      "List the calendars on the user's device: id, title, account, and "
      "whether events can be added to it.";

  @override
  Future<Object?> perform(void _) async => [
    for (final calendar in await integration.calendars()) calendar.toJson(),
  ];
}

typedef EventQuery = ({
  DateTime from,
  DateTime to,
  Set<String> calendars,
  String? text,
});

class CalendarEventsTool extends IntegrationCallTool<EventQuery> {
  CalendarEventsTool(super.offer, this.integration);

  /// More than a person reads in one answer; a wider question narrows.
  static const _limit = 200;

  @override
  final CalendarIntegration integration;

  @override
  String get name => "calendar_events";

  @override
  Phrase? get runningLabel => Phrase((tr) => tr.transcript.readingTheCalendar);

  @override
  String get failure => "The calendar could not be read";

  @override
  String get description =>
      "Read the events on the user's calendars between two times; a "
      "repeating event comes once per occurrence, each with its own id. "
      "Times are ISO 8601, in the device's local time where no offset is "
      "given. Without `from` it starts today; without `to` it runs a week.";

  @override
  Map<String, dynamic> get schema => const {
    "type": "object",
    "properties": {
      "from": {"type": "string", "description": "ISO 8601 start."},
      "to": {"type": "string", "description": "ISO 8601 end."},
      "calendars": {
        "type": "array",
        "items": {"type": "string"},
        "description": "Only these calendar ids, from `calendar_list`.",
      },
      "query": {
        "type": "string",
        "description": "Only events whose title, place or notes say this.",
      },
    },
  };

  @override
  EventQuery parse(ToolArgs args) {
    final now = DateTime.now();
    final from = args.time("from") ?? DateTime(now.year, now.month, now.day);
    final to = args.time("to") ?? from.add(const Duration(days: 7));
    if (!to.isAfter(from)) throw const ToolArgError("`to` is after `from`.");
    return (
      from: from,
      to: to,
      calendars: args.strings("calendars").toSet(),
      text: args.string("query"),
    );
  }

  @override
  Future<String> describe(EventQuery request) async =>
      "${shortDate(request.from, AppLanguage.english.translations)} to ${shortDate(request.to, AppLanguage.english.translations)}";

  @override
  Future<Object?> perform(EventQuery request) async {
    final events = [
      for (final event in await integration.events(request.from, request.to))
        if ((request.calendars.isEmpty ||
                request.calendars.contains(event.calendarId)) &&
            (request.text == null || event.mentions(request.text!)))
          event,
    ]..sort((a, b) => a.start.compareTo(b.start));
    final answer = {
      "events": [for (final event in events.take(_limit)) event.toJson()],
      if (events.length > _limit)
        "note": "${events.length - _limit} more; ask for a shorter span.",
    };
    if (events.isEmpty) return answer;
    return WithCard(answer, _agendaOf(request.from, events));
  }

  /// Fewer than the model is sent: a card is glanced at, not read through.
  static const _shown = 30;

  static Agenda _agendaOf(DateTime from, List<CalendarEvent> events) => Agenda(
    firstDay: from,
    events: [
      for (final event in events.take(_shown))
        AgendaEvent(
          title: event.title,
          start: event.start,
          end: event.end,
          allDay: event.allDay,
          location: event.location,
        ),
    ],
    more: events.length > _shown ? events.length - _shown : 0,
  );
}

/// [existing] is the event a change names, fetched once for the banner and
/// the save both.
typedef EventSave = ({
  String? id,
  Future<CalendarEvent>? existing,
  EventFields fields,
  EventSpan span,
});

/// Adds an event, or changes one when given its id.
class CalendarSaveTool extends IntegrationCallTool<EventSave> {
  CalendarSaveTool(super.offer, this.integration);

  @override
  final CalendarIntegration integration;

  @override
  String get name => "calendar_save_event";

  @override
  bool get changes => true;

  @override
  String get failure => "The event could not be saved";

  @override
  String get description =>
      "Add an event to the user's calendar, or change one by its `id` from "
      "`calendar_events`, where only the fields given change. A new event "
      "needs `title`, `start` and `end`; without `calendar` it goes in the "
      "default one. For an all-day event give dates, `end` being its last "
      "day. Changing a repeating event changes the one occurrence unless "
      "`span` is `series`.";

  @override
  Map<String, dynamic> get schema => {
    "type": "object",
    "properties": {
      "id": {"type": "string", "description": "The event to change."},
      "span": {
        "type": "string",
        "enum": [for (final span in EventSpan.values) span.name],
      },
      "title": {"type": "string"},
      "start": {"type": "string", "description": "ISO 8601."},
      "end": {"type": "string", "description": "ISO 8601."},
      "all_day": {"type": "boolean"},
      "calendar": {"type": "string", "description": "A calendar id."},
      "location": {"type": "string"},
      "notes": {"type": "string"},
      "alerts": {
        "type": "array",
        "items": {"type": "integer"},
        "description": "Alerts, in minutes before the start.",
      },
    },
  };

  @override
  EventSave parse(ToolArgs args) {
    final id = args.string("id");
    final allDay = args.boolean("all_day");
    final start = args.time("start");
    final end = args.time("end");
    if (id == null) {
      if (args.string("title") == null || start == null || end == null) {
        throw const ToolArgError(
          "A new event needs `title`, `start` and `end`.",
        );
      }
    }
    if (start != null && end != null && end.isBefore(start)) {
      throw ToolArgError("`end` is not before `start`.");
    }
    final fields = EventFields(
      calendarId: args.string("calendar"),
      title: args.string("title"),
      start: start,
      end: end,
      allDay: allDay,
      location: args.string("location"),
      notes: args.string("notes"),
      alertMinutes: args.has("alerts") ? args.integers("alerts") : null,
    );
    final span = args.choice("span", EventSpan.values) ?? EventSpan.occurrence;
    return (
      id: id,
      // Asked last, once nothing left to read can refuse the call.
      existing: id == null ? null : integration.event(id),
      span: span,
      fields: fields,
    );
  }

  @override
  Future<String> describe(EventSave request) async {
    final id = request.id;
    final fields = request.fields;
    if (id == null) {
      return "Add “${fields.title}” ${_when(fields.start!, fields.allDay)}";
    }
    return "Change ${_named(await request.existing!, request.span)}";
  }

  @override
  Future<Object?> perform(EventSave request) async {
    final id = request.id;
    var fields = request.fields;
    // A change that leaves `all_day` out keeps the event's own, and its
    // dates are read the same way.
    final allDay = fields.allDay ?? (await request.existing)?.allDay ?? false;
    if (allDay) fields = fields.inDays();
    final event = id == null
        ? await integration.create(fields)
        : await integration.update(id, fields, request.span);
    return event.toJson();
  }
}

typedef EventRemoval = ({String id, EventSpan span});

class CalendarDeleteTool extends IntegrationCallTool<EventRemoval> {
  CalendarDeleteTool(super.offer, this.integration);

  @override
  final CalendarIntegration integration;

  @override
  String get name => "calendar_delete_event";

  @override
  bool get changes => true;

  @override
  String get failure => "The event could not be deleted";

  @override
  String get description =>
      "Delete an event from the user's calendar by its `id` from "
      "`calendar_events`: of a repeating event, the one occurrence unless "
      "`span` is `series`.";

  @override
  Map<String, dynamic> get schema => {
    "type": "object",
    "properties": {
      "id": {"type": "string"},
      "span": {
        "type": "string",
        "enum": [for (final span in EventSpan.values) span.name],
      },
    },
    "required": ["id"],
  };

  @override
  EventRemoval parse(ToolArgs args) => (
    id: args.requireString("id"),
    span: args.choice("span", EventSpan.values) ?? EventSpan.occurrence,
  );

  @override
  Future<String> describe(EventRemoval request) async {
    return "Delete ${_named(await integration.event(request.id), request.span)}";
  }

  @override
  Future<Object?> perform(EventRemoval request) async {
    await integration.delete(request.id, request.span);
    return "Deleted.";
  }
}

/// An event as the approval banner names it: its title, when, and whether
/// the change reaches every occurrence.
String _named(CalendarEvent event, EventSpan span) {
  final scope = event.repeats && span == EventSpan.series
      ? ", every occurrence"
      : "";
  return "“${event.title}” ${_when(event.start, event.allDay)}$scope";
}

String _when(DateTime start, bool? allDay) => allDay == true
    ? "on ${shortDate(start, AppLanguage.english.translations)}"
    : describeFire(start, DateTime.now(), AppLanguage.english.translations);
