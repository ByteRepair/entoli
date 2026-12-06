import "dart:convert";

import "package:entoli_core/agent/integrations/calendar/calendar_integration.dart";
import "package:entoli_core/agent/integrations/calendar/tasks_integration.dart";
import "package:entoli_core/agent/integrations/integration.dart";
import "package:uuid/uuid.dart";

import "ical.dart";
import "recurrence.dart";
import "zoneinfo.dart";

/// Which kind of book a calendar or task list is.
enum IcalKind { calendar, tasks }

/// A calendar or task list as its owner names it.
class IcalSource {
  const IcalSource({required this.uid, required this.name, this.account});

  final String uid;
  final String name;
  final String? account;
}

/// A calendar or task list of iCalendar components: Evolution's, or a
/// CalDAV server's.
abstract interface class IcalBook {
  IcalSource get source;
  bool get writable;

  /// The events overlapping [from] to [to]: each series whole, and every
  /// occurrence of it changed on its own as a component of its own.
  Future<List<IcalComponent>> events(DateTime from, DateTime to);

  Future<List<IcalComponent>> todos();

  /// The component [uid] names: the series where [rid] is empty, else the
  /// occurrence changed on its own; throws where there is none.
  Future<IcalComponent> object(String uid, String rid);

  /// Adds [component], answering its UID.
  Future<String> create(IcalComponent component);

  /// Writes [component] back: the series, or where [occurrence] the one
  /// occurrence its RECURRENCE-ID names.
  Future<void> modify(IcalComponent component, {required bool occurrence});

  /// Removes the series [uid] names, or where [occurrence] the one
  /// occurrence [rid] names.
  Future<void> remove(String uid, String rid, {required bool occurrence});
}

/// Where an integration's calendars and task lists come from.
abstract interface class IcalBooks {
  /// Every book of [kind].
  Future<List<IcalBook>> books(IcalKind kind);

  /// The book of [kind] that [uid] names, or null where there is none.
  Future<IcalBook?> book(IcalKind kind, String uid);
}

/// What names one component to the model: the source it is in, its UID,
/// and its recurrence id where it is one occurrence. Opaque, so encoded.
class _Ref {
  const _Ref(this.source, this.uid, [this.rid = ""]);

  final String source;
  final String uid;
  final String rid;

  String get id => base64Url
      .encode(utf8.encode([source, uid, rid].join("\u0000")))
      .replaceAll("=", "");

  static _Ref parse(String id) {
    try {
      final padded = id.padRight((id.length + 3) ~/ 4 * 4, "=");
      final parts = utf8.decode(base64Url.decode(padded)).split("\u0000");
      if (parts.length == 3) return _Ref(parts[0], parts[1], parts[2]);
    } on FormatException {
      // Answered below.
    }
    throw ToolArgError("There is no event or task with the id $id.");
  }
}

/// A calendar whose events are iCalendar components in [store]'s books,
/// each series expanded into its occurrences here. Evolution's and a CalDAV
/// server's are the two.
abstract class IcalCalendar extends CalendarIntegration {
  IcalCalendar(this.store);

  final IcalBooks store;

  @override
  Future<List<Calendar>> calendars() async => [
    for (final book in await _books())
      Calendar(
        id: book.source.uid,
        title: book.source.name,
        account: book.source.account,
        writable: book.writable,
      ),
  ];

  Future<List<IcalBook>> _books() => store.books(IcalKind.calendar);

  Future<IcalBook> _book(String uid) async =>
      await store.book(IcalKind.calendar, uid) ??
      (throw ToolArgError("There is no calendar with the id $uid."));

  @override
  Future<List<CalendarEvent>> events(DateTime from, DateTime to) async {
    final books = await _books();
    final answers = await Future.wait([
      for (final book in books) book.events(from, to),
    ]);
    final events = <CalendarEvent>[];
    for (final (i, book) in books.indexed) {
      final components = answers[i].where((c) => c.name == "VEVENT").toList();
      // Each series' moved or changed occurrences, by the instant each
      // replaced: a RECURRENCE-ID may be written in another form than its
      // series' start.
      final overridden = <String, Set<DateTime>>{};
      for (final c in components) {
        if (c["RECURRENCE-ID"] case final rid?) {
          overridden
              .putIfAbsent(c["UID"]?.value ?? "", () => {})
              .add(icalInstant(IcalTime.parse(rid)));
        }
      }
      for (final component in components) {
        events.addAll(
          _occurrences(book.source.uid, component, from, to, overridden),
        );
      }
    }
    return events;
  }

  /// [component]'s occurrences overlapping [from] to [to]: itself, or a
  /// repeating event once per occurrence its rule names and no override
  /// replaced.
  Iterable<CalendarEvent> _occurrences(
    String source,
    IcalComponent component,
    DateTime from,
    DateTime to,
    Map<String, Set<DateTime>> overridden,
  ) sync* {
    if (component["STATUS"]?.value == "CANCELLED") return;
    final uid = component["UID"]?.value ?? "";
    final rid = component["RECURRENCE-ID"]?.value;
    final rule = component["RRULE"];
    final start = component["DTSTART"];
    if (start == null) return;
    final first = IcalTime.parse(start);
    if (rid != null || rule == null) {
      final event = _event(_Ref(source, uid, rid ?? ""), component, first);
      if (event.end.isAfter(from) && event.start.isBefore(to)) yield event;
      return;
    }
    final recurrence = RecurrenceRule.tryParse(
      rule.value,
      untilWall: (until) =>
          _wallIn(first, IcalTime.parse(IcalProperty("UNTIL", until))),
    );
    if (recurrence == null) {
      // A rule this does not expand: listed once, as repeating.
      yield _event(_Ref(source, uid), component, first);
      return;
    }
    final excluded = {
      for (final exdate in component.all("EXDATE"))
        for (final value in exdate.value.split(","))
          _wallIn(
            first,
            IcalTime.parse(IcalProperty("EXDATE", value, exdate.params)),
          ),
    };
    final replaced = overridden[uid] ?? const {};
    final length = _length(component);
    // Every occurrence from the first is walked, so one that has ended is
    // passed over before anything is built for it.
    for (final wall in recurrence.occurrences(first.wall)) {
      final at = first.withWall(wall);
      final instant = icalInstant(at);
      if (!instant.isBefore(to)) return;
      final ends = at.date
          ? icalInstant(at.withWall(wall.add(length)))
          : instant.add(length);
      if (!ends.isAfter(from)) continue;
      if (excluded.contains(wall) || replaced.contains(instant)) continue;
      yield _event(_Ref(source, uid, at.value), component, at);
    }
  }

  CalendarEvent _event(_Ref ref, IcalComponent c, IcalTime start) {
    final begins = icalInstant(start);
    final length = _length(c);
    return CalendarEvent(
      id: ref.id,
      calendarId: ref.source,
      title: c["SUMMARY"]?.text ?? "",
      start: begins,
      end: start.date
          ? icalInstant(start.withWall(start.wall.add(length)))
          : begins.add(length),
      allDay: start.date,
      location: c["LOCATION"]?.text,
      notes: c["DESCRIPTION"]?.text,
      repeats: c["RRULE"] != null || c["RECURRENCE-ID"] != null,
    );
  }

  @override
  Future<CalendarEvent> event(String id) async {
    final ref = _Ref.parse(id);
    final component = await _componentOf(ref);
    final start = component["DTSTART"];
    if (start == null) throw StateError("the event has no start");
    return _event(ref, component, IcalTime.parse(start));
  }

  /// The component [ref] names: the series, or one occurrence, built from
  /// the series where the book keeps none of its own.
  Future<IcalComponent> _componentOf(_Ref ref) async {
    final book = await _book(ref.source);
    if (ref.rid.isEmpty) return book.object(ref.uid, "");
    try {
      final instance = await book.object(ref.uid, ref.rid);
      if (instance["RECURRENCE-ID"] != null) return instance;
    } catch (_) {
      // An occurrence nobody changed is not an object of its own.
    }
    return _instance(await book.object(ref.uid, ""), ref.rid);
  }

  /// One occurrence of [series] as an object of its own, as changing it
  /// alone needs.
  static IcalComponent _instance(IcalComponent series, String rid) {
    final instance = series.copy();
    final start = IcalTime.parse(series["DTSTART"]!);
    final at = start.withWall(
      IcalTime.parse(IcalProperty("RECURRENCE-ID", rid)).wall,
    );
    final length = _length(series);
    for (final name in ["RRULE", "RDATE", "EXDATE", "DURATION"]) {
      instance.put(name, null);
    }
    instance.put("DTSTART", at.property("DTSTART"));
    instance.put("DTEND", at.withWall(at.wall.add(length)).property("DTEND"));
    instance.put("RECURRENCE-ID", at.property("RECURRENCE-ID"));
    return instance;
  }

  @override
  Future<CalendarEvent> create(EventFields fields) async {
    final book = fields.calendarId == null
        ? (await _books()).firstWhere(
            (b) => b.writable,
            orElse: () => throw StateError("No calendar can be written."),
          )
        : await _book(fields.calendarId!);
    final component = IcalComponent("VEVENT", [
      IcalProperty("UID", _newUid()),
      IcalProperty("DTSTAMP", utcStamp(DateTime.now())),
    ]);
    _apply(component, fields);
    final uid = await book.create(component);
    return _event(
      _Ref(book.source.uid, uid),
      component,
      IcalTime.parse(component["DTSTART"]!),
    );
  }

  @override
  Future<CalendarEvent> update(
    String id,
    EventFields fields,
    EventSpan span,
  ) async {
    var ref = _Ref.parse(id);
    if (span == EventSpan.series) ref = _Ref(ref.source, ref.uid);
    final component = await _componentOf(ref);
    _apply(component, fields);
    final book = await _book(ref.source);
    await book.modify(component, occurrence: ref.rid.isNotEmpty);
    return _event(ref, component, IcalTime.parse(component["DTSTART"]!));
  }

  @override
  Future<void> delete(String id, EventSpan span) async {
    final ref = _Ref.parse(id);
    final book = await _book(ref.source);
    if (span == EventSpan.series || ref.rid.isEmpty) {
      await book.remove(ref.uid, "", occurrence: false);
    } else {
      await book.remove(ref.uid, ref.rid, occurrence: true);
    }
  }

  /// Writes [fields] into [c]: times in UTC, or as dates for an all-day
  /// event, and the alerts as display alarms.
  static void _apply(IcalComponent c, EventFields fields) {
    c.putText("SUMMARY", fields.title ?? c["SUMMARY"]?.text);
    if (fields.location != null) c.putText("LOCATION", fields.location);
    if (fields.notes != null) c.putText("DESCRIPTION", fields.notes);
    final wasAllDay = c["DTSTART"]?.params["VALUE"] == "DATE";
    final allDay = fields.allDay ?? wasAllDay;
    final start = fields.start;
    final end = fields.end;
    if (start != null || fields.allDay != null) {
      final old = c["DTSTART"];
      final at =
          start ??
          (old == null ? DateTime.now() : icalInstant(IcalTime.parse(old)));
      c.put("DTSTART", _timeOf(at, allDay).property("DTSTART"));
    }
    if (end != null || fields.allDay != null) {
      c.put("DURATION", null);
      final at =
          end ??
          icalInstant(
            IcalTime.parse(c["DTSTART"]!),
          ).add(allDay ? const Duration(days: 1) : const Duration(hours: 1));
      c.put("DTEND", _timeOf(at, allDay).property("DTEND"));
    }
    final alerts = fields.alertMinutes;
    if (alerts != null) {
      c.components.removeWhere((alarm) => alarm.name == "VALARM");
      for (final minutes in alerts) {
        c.components.add(
          IcalComponent("VALARM", [
            IcalProperty("ACTION", "DISPLAY"),
            IcalProperty(
              "DESCRIPTION",
              IcalProperty.escape(c["SUMMARY"]?.text ?? ""),
            ),
            IcalProperty("TRIGGER", "-PT${minutes}M"),
          ]),
        );
      }
    }
  }

  static IcalTime _timeOf(DateTime time, bool allDay) => allDay
      ? IcalTime(DateTime.utc(time.year, time.month, time.day), date: true)
      : IcalTime(time.toUtc(), utc: true);

  /// How long [c] lasts, from DTEND or DURATION; a day for an all-day event
  /// with neither, nothing for a timed one.
  static Duration _length(IcalComponent c) {
    final start = c["DTSTART"];
    if (start == null) return Duration.zero;
    final begins = IcalTime.parse(start);
    if (c["DTEND"] case final end?) {
      final ends = IcalTime.parse(end);
      return begins.date
          ? ends.wall.difference(begins.wall)
          : icalInstant(ends).difference(icalInstant(begins));
    }
    if (c["DURATION"] case final duration?) return _duration(duration.value);
    return begins.date ? const Duration(days: 1) : Duration.zero;
  }

  /// An iCalendar DURATION: `P1D`, `PT1H30M`, `P2W`.
  static final _durationPattern = RegExp(
    r"^([-+])?P(?:(\d+)W)?(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?)?$",
  );

  static Duration _duration(String value) {
    final match = _durationPattern.firstMatch(value);
    if (match == null) return Duration.zero;
    int at(int i) => int.parse(match.group(i) ?? "0");
    final duration = Duration(
      days: at(2) * 7 + at(3),
      hours: at(4),
      minutes: at(5),
      seconds: at(6),
    );
    return match.group(1) == "-" ? -duration : duration;
  }
}

/// The task lists of an [IcalCalendar]'s store, under it.
abstract class IcalTasks extends TasksIntegration {
  IcalTasks(this.store);

  final IcalBooks store;

  Future<List<IcalBook>> _books() => store.books(IcalKind.tasks);

  Future<IcalBook> _book(String uid) async =>
      await store.book(IcalKind.tasks, uid) ??
      (throw ToolArgError("There is no task list with the id $uid."));

  @override
  Future<List<TaskList>> lists() async => [
    for (final book in await _books())
      TaskList(
        id: book.source.uid,
        title: book.source.name,
        account: book.source.account,
        writable: book.writable,
      ),
  ];

  @override
  Future<List<TaskItem>> tasks({required bool includeCompleted}) async {
    final books = await _books();
    final answers = await Future.wait([for (final book in books) book.todos()]);
    return [
      for (final (i, book) in books.indexed)
        for (final component in answers[i])
          if (component.name == "VTODO")
            if (_task(book.source.uid, component) case final task
                when includeCompleted || !task.completed)
              task,
    ];
  }

  @override
  Future<TaskItem> task(String id) async {
    final ref = _Ref.parse(id);
    return _task(
      ref.source,
      await (await _book(ref.source)).object(ref.uid, ""),
    );
  }

  @override
  Future<TaskItem> create(TaskFields fields) async {
    final book = fields.listId == null
        ? (await _books()).firstWhere(
            (b) => b.writable,
            orElse: () => throw StateError("No task list can be written."),
          )
        : await _book(fields.listId!);
    final component = IcalComponent("VTODO", [
      IcalProperty("UID", _newUid()),
      IcalProperty("DTSTAMP", utcStamp(DateTime.now())),
      IcalProperty("STATUS", "NEEDS-ACTION"),
    ]);
    _apply(component, fields);
    final uid = await book.create(component);
    component.put("UID", IcalProperty("UID", uid));
    return _task(book.source.uid, component);
  }

  @override
  Future<TaskItem> update(String id, TaskFields fields) async {
    final ref = _Ref.parse(id);
    final book = await _book(ref.source);
    final component = await book.object(ref.uid, "");
    _apply(component, fields);
    await book.modify(component, occurrence: false);
    return _task(ref.source, component);
  }

  @override
  Future<void> delete(String id) async {
    final ref = _Ref.parse(id);
    await (await _book(ref.source)).remove(ref.uid, "", occurrence: false);
  }

  static TaskItem _task(String source, IcalComponent c) {
    final due = c["DUE"];
    final dueTime = due == null ? null : IcalTime.parse(due);
    final priority = int.tryParse(c["PRIORITY"]?.value ?? "") ?? 0;
    return TaskItem(
      id: _Ref(source, c["UID"]?.value ?? "").id,
      listId: source,
      title: c["SUMMARY"]?.text ?? "",
      notes: c["DESCRIPTION"]?.text,
      due: dueTime == null
          ? null
          : TaskDue(icalInstant(dueTime), hasTime: !dueTime.date),
      completed: c["STATUS"]?.value == "COMPLETED" || c["COMPLETED"] != null,
      priority: switch (priority) {
        0 => TaskPriority.none,
        < 5 => TaskPriority.high,
        5 => TaskPriority.medium,
        _ => TaskPriority.low,
      },
    );
  }

  static void _apply(IcalComponent c, TaskFields fields) {
    if (fields.title != null) c.putText("SUMMARY", fields.title);
    if (fields.notes != null) c.putText("DESCRIPTION", fields.notes);
    if (fields.due case final due?) {
      c.put(
        "DUE",
        (due.hasTime
                ? IcalTime(due.at.toUtc(), utc: true)
                : IcalTime(
                    DateTime.utc(due.at.year, due.at.month, due.at.day),
                    date: true,
                  ))
            .property("DUE"),
      );
    } else if (fields.clearDue) {
      c.put("DUE", null);
    }
    if (fields.priority case final priority?) {
      c.put(
        "PRIORITY",
        IcalProperty("PRIORITY", switch (priority) {
          TaskPriority.none => "0",
          TaskPriority.high => "1",
          TaskPriority.medium => "5",
          TaskPriority.low => "9",
        }),
      );
    }
    switch (fields.completed) {
      case true:
        c.put("STATUS", IcalProperty("STATUS", "COMPLETED"));
        c.put("COMPLETED", IcalProperty("COMPLETED", utcStamp(DateTime.now())));
        c.put("PERCENT-COMPLETE", IcalProperty("PERCENT-COMPLETE", "100"));
      case false:
        c.put("STATUS", IcalProperty("STATUS", "NEEDS-ACTION"));
        c.put("COMPLETED", null);
        c.put("PERCENT-COMPLETE", null);
      case null:
    }
  }
}

/// The instant [time] is: a date at the device's local midnight, a zoned
/// time through the tz database, a floating one in the device's zone.
DateTime icalInstant(IcalTime time) {
  final w = time.wall;
  if (time.utc) return w.toLocal();
  if (time.date) return DateTime(w.year, w.month, w.day);
  if (time.zone case final zone? when Zone.named(zone) != null) {
    return Zone.named(zone)!.instantOf(w).toLocal();
  }
  return DateTime(w.year, w.month, w.day, w.hour, w.minute, w.second);
}

/// [other] as a wall time in [frame]'s frame, so an UNTIL or EXDATE in UTC
/// compares with occurrences in the event's zone.
DateTime _wallIn(IcalTime frame, IcalTime other) {
  if (frame.date || other.date) {
    return DateTime.utc(
      other.wall.year,
      other.wall.month,
      other.wall.day,
      frame.wall.hour,
      frame.wall.minute,
      frame.wall.second,
    );
  }
  final instant = icalInstant(other);
  if (frame.utc) return instant.toUtc();
  if (frame.zone case final zone? when Zone.named(zone) != null) {
    return Zone.named(zone)!.wallOf(instant);
  }
  final local = instant.toLocal();
  return DateTime.utc(
    local.year,
    local.month,
    local.day,
    local.hour,
    local.minute,
    local.second,
  );
}

String utcStamp(DateTime time) => IcalTime(time.toUtc(), utc: true).value;

String _newUid() => "${const Uuid().v4()}@entoli";
