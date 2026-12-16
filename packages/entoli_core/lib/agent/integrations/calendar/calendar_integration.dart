import "../../../model/cards/agenda.dart";
import "../../../model/date_words.dart" show describeFire, shortDate;
import "../../../model/l10n/translation.dart";
import "../../../model/log.dart" show logFailure;
import "../../tools/agent_tool.dart";
import "../integration.dart";
import "../tool_answer.dart";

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

/// What the user has answered an invitation.
enum InvitationResponse { unanswered, accepted, tentative, declined }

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
    this.invitation,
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

  /// The user's answer where someone else invited them, null where nobody
  /// did or the platform does not say.
  final InvitationResponse? invitation;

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
    "invitation": ?invitation?.name,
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

  /// The names of the fields [held] does not have as asked for here. The
  /// alerts are not checked: an event does not say its own.
  List<String> missingFrom(CalendarEvent held) => [
    if (calendarId != null && calendarId != held.calendarId) "calendar",
    if (_textDiffers(title, held.title)) "title",
    if (_timeDiffers(start, held.start)) "start",
    if (_timeDiffers(end, held.end)) "end",
    if (allDay != null && allDay != held.allDay) "all_day",
    if (_textDiffers(location, held.location)) "location",
    if (_textDiffers(notes, held.notes)) "notes",
  ];

  static bool _timeDiffers(DateTime? asked, DateTime held) =>
      asked != null && !asked.isAtSameMomentAs(held);

  /// A store may respell line endings and trim the edges.
  static bool _textDiffers(String? asked, String? held) {
    String plain(String text) => text.replaceAll("\r\n", "\n").trim();
    return asked != null && plain(asked) != plain(held ?? "");
  }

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

  /// Whether the calendar's account syncs after a save is answered, and so
  /// may put back what was there before.
  bool get syncsLater => false;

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
    if (this case final AnswersInvitations answers)
      CalendarRespondTool(offer, this, answers),
    if (this case final ShowsInvitations shows)
      CalendarOpenInvitationTool(offer, this, shows),
  ];
}

/// A calendar an app may answer an invitation in: the account it syncs with
/// tells the organizer.
abstract interface class AnswersInvitations {
  Future<CalendarEvent> respond(
    String id,
    InvitationResponse response,
    EventSpan span,
  );
}

/// A calendar where only the user may answer, on the system's own sheet:
/// EventKit gives an app no way to set the response.
abstract interface class ShowsInvitations {
  /// Opens the event [id] names and answers once the user closes it: the
  /// event as they left it, or null where it is no longer on the calendar.
  Future<CalendarEvent?> showInvitation(String id);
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
      "${shortDate(request.from, englishWords)} to ${shortDate(request.to, englishWords)}";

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
    return ToolAnswer(answer, card: _agendaOf(request.from, events));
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
      "`span` is `series`. This does not answer an invitation: the organizer "
      "is told nothing.";

  @override
  Map<String, dynamic> get schema => {
    "type": "object",
    "properties": {
      "id": {"type": "string", "description": "The event to change."},
      "span": _spanSchema,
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
      throw const ToolArgError("`end` is not before `start`.");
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
    final span = _spanOf(args);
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
    final saved = await _SavedEvent.readBack(integration, event, fields);
    return ToolAnswer(
      saved.event.toJson(),
      notes: [
        ?saved.problem,
        if (id != null && integration.syncsLater)
          "Saved on this device. The calendar's account syncs after this and "
              "may put the old event back, so read it again before saying "
              "later that the change still stands.",
      ],
    );
  }
}

/// An event as the calendar holds it after a save, and the [problem] the
/// model is told of where that is not what was asked for: a store may take a
/// save without an error and not keep it.
class _SavedEvent {
  const _SavedEvent(this.event, [this.problem]);

  static Future<_SavedEvent> readBack(
    CalendarIntegration calendar,
    CalendarEvent saved,
    EventFields asked,
  ) async {
    // The id of a changed occurrence may name its series, whose fields are
    // not the occurrence's.
    if (saved.repeats) return _SavedEvent(saved);
    try {
      final held = await calendar.event(saved.id);
      final lost = asked.missingFrom(held);
      return _SavedEvent(
        held,
        lost.isEmpty
            ? null
            : "The calendar did not keep the change to: ${lost.join(", ")}. "
                  "Tell the user; do not say it was saved.",
      );
    } catch (e) {
      logFailure("calendar", "a saved event could not be read back: $e");
      return _SavedEvent(
        saved,
        "The save was accepted, but the event could not be read back. Check "
        "with `calendar_events` before saving it again.",
      );
    }
  }

  final CalendarEvent event;
  final String? problem;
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
      "span": _spanSchema,
    },
    "required": ["id"],
  };

  @override
  EventRemoval parse(ToolArgs args) =>
      (id: args.requireString("id"), span: _spanOf(args));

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

typedef InvitationAnswer = ({
  String id,
  Future<CalendarEvent> existing,
  InvitationResponse response,
  EventSpan span,
});

class CalendarRespondTool extends IntegrationCallTool<InvitationAnswer> {
  CalendarRespondTool(super.offer, this.integration, this._answers);

  @override
  final CalendarIntegration integration;

  final AnswersInvitations _answers;

  static const _responses = [
    InvitationResponse.accepted,
    InvitationResponse.tentative,
    InvitationResponse.declined,
  ];

  @override
  String get name => "calendar_respond";

  @override
  bool get changes => true;

  @override
  String get failure => "The invitation could not be answered";

  @override
  String get description =>
      "Accept, tentatively accept or decline an invitation on the user's "
      "calendar, by the event's `id` from `calendar_events`, where "
      "`invitation` is the user's answer so far. The calendar's account "
      "passes the answer to the organizer. Only for an answer the user gave "
      "in this conversation. Of a repeating event it answers the one "
      "occurrence unless `span` is `series`.";

  @override
  Map<String, dynamic> get schema => {
    "type": "object",
    "properties": {
      "id": {"type": "string"},
      "response": {
        "type": "string",
        "enum": [for (final response in _responses) response.name],
      },
      "span": _spanSchema,
    },
    "required": ["id", "response"],
  };

  @override
  InvitationAnswer parse(ToolArgs args) {
    final id = args.requireString("id");
    final response = args.choice("response", _responses);
    if (response == null) throw const ToolArgError("`response` is missing.");
    final span = _spanOf(args);
    return (
      id: id,
      response: response,
      span: span,
      // Asked last, once nothing left to read can refuse the call.
      existing: integration.event(id),
    );
  }

  @override
  Future<String> describe(InvitationAnswer request) async {
    final verb = switch (request.response) {
      InvitationResponse.accepted => "Accept",
      InvitationResponse.tentative => "Tentatively accept",
      _ => "Decline",
    };
    return "$verb ${_named(await request.existing, request.span)}";
  }

  @override
  Future<Object?> perform(InvitationAnswer request) async {
    if ((await request.existing).invitation == null) {
      throw const ToolArgError(
        "That event is not an invitation to the user, so there is nothing "
        "to answer.",
      );
    }
    final event = await _answers.respond(
      request.id,
      request.response,
      request.span,
    );
    return event.toJson();
  }
}

/// Not gated: it opens in front of the user, who answers or does not.
class CalendarOpenInvitationTool extends IntegrationCallTool<String> {
  CalendarOpenInvitationTool(super.offer, this.integration, this._shows);

  @override
  final CalendarIntegration integration;

  final ShowsInvitations _shows;

  @override
  String get name => "calendar_open_invitation";

  @override
  String get failure => "The invitation could not be opened";

  @override
  String get description =>
      "Open an invitation, by the event's `id` from `calendar_events`, for "
      "the user to accept or decline it themselves: this device lets no app "
      "answer for them. Use it when they ask to answer one. It returns once "
      "they close it, with the event as they left it; `invitation` is their "
      "answer, so do not say it was answered unless it says so.";

  @override
  Map<String, dynamic> get schema => const {
    "type": "object",
    "properties": {
      "id": {"type": "string"},
    },
    "required": ["id"],
  };

  @override
  String parse(ToolArgs args) => args.requireString("id");

  @override
  Future<String> describe(String request) async =>
      "Open ${_named(await integration.event(request), EventSpan.occurrence)}";

  @override
  Future<Object?> perform(String request) async =>
      (await _shows.showInvitation(request))?.toJson() ??
      "The event is no longer on the calendar: the user declined it or "
          "deleted it.";
}

final _spanSchema = {
  "type": "string",
  "enum": [for (final span in EventSpan.values) span.name],
};

EventSpan _spanOf(ToolArgs args) =>
    args.choice("span", EventSpan.values) ?? EventSpan.occurrence;

/// An event as the approval banner names it: its title, when, and whether
/// the change reaches every occurrence.
String _named(CalendarEvent event, EventSpan span) {
  final scope = event.repeats && span == EventSpan.series
      ? ", every occurrence"
      : "";
  return "“${event.title}” ${_when(event.start, event.allDay)}$scope";
}

String _when(DateTime start, bool? allDay) => allDay == true
    ? "on ${shortDate(start, englishWords)}"
    : describeFire(start, DateTime.now(), englishWords);
