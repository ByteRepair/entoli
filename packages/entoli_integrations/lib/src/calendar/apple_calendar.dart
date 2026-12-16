import "package:entoli_core/agent/integrations/calendar/calendar_integration.dart";
import "package:entoli_core/agent/integrations/calendar/tasks_integration.dart";
import "package:entoli_core/agent/integrations/integration.dart";

import "apple_calendar.g.dart";

/// The calendar from EventKit, on iOS and macOS, with its reminders as the
/// tasks under it.
class AppleCalendar extends CalendarIntegration {
  final _api = AppleCalendarApi();

  @override
  bool get syncsLater => true;

  @override
  final List<Integration> children = [AppleTasks()];

  @override
  Future<IntegrationAccess> access() async => appleAccess(await _api.access());

  @override
  Future<IntegrationAccess> requestAccess() async =>
      appleAccess(await _api.requestAccess());

  @override
  Future<void> openSystemSettings() => _api.openSystemSettings();

  @override
  Future<List<Calendar>> calendars() async => [
    for (final c in await _api.calendars())
      Calendar(
        id: c.id,
        title: c.title,
        account: c.account,
        writable: c.writable,
      ),
  ];

  @override
  Future<List<CalendarEvent>> events(DateTime from, DateTime to) async => [
    for (final event in await _api.events(
      from.millisecondsSinceEpoch,
      to.millisecondsSinceEpoch,
    ))
      _event(event),
  ];

  @override
  Future<CalendarEvent> event(String id) async => _event(await _api.event(id));

  @override
  Future<CalendarEvent> create(EventFields fields) async =>
      _event(await _api.create(_fields(fields)));

  @override
  Future<CalendarEvent> update(
    String id,
    EventFields fields,
    EventSpan span,
  ) async =>
      _event(await _api.update(id, _fields(fields), span == EventSpan.series));

  @override
  Future<void> delete(String id, EventSpan span) =>
      _api.delete(id, span == EventSpan.series);

  static CalendarEvent _event(AppleEvent e) => CalendarEvent(
    id: e.id,
    calendarId: e.calendarId,
    title: e.title,
    start: DateTime.fromMillisecondsSinceEpoch(e.startMs),
    end: DateTime.fromMillisecondsSinceEpoch(e.endMs),
    allDay: e.allDay,
    location: e.location,
    notes: e.notes,
    repeats: e.repeats,
    invitation: switch (e.invitation) {
      final answer? => InvitationResponse.values.byName(answer.name),
      null => null,
    },
  );

  static AppleEventFields _fields(EventFields f) => AppleEventFields(
    calendarId: f.calendarId,
    title: f.title,
    startMs: f.start?.millisecondsSinceEpoch,
    endMs: f.end?.millisecondsSinceEpoch,
    allDay: f.allDay,
    location: f.location,
    notes: f.notes,
    alertMinutes: f.alertMinutes,
  );
}

/// iOS has a sheet that shows an event, with the buttons that answer an
/// invitation; macOS has none.
class IosCalendar extends AppleCalendar implements ShowsInvitations {
  @override
  Future<CalendarEvent?> showInvitation(String id) async =>
      switch (await _api.showInvitation(id)) {
        final event? => AppleCalendar._event(event),
        null => null,
      };
}

/// EventKit's reminders: a permission of their own, under the calendar.
class AppleTasks extends TasksIntegration {
  final _api = AppleTasksApi();

  @override
  Future<IntegrationAccess> access() async => appleAccess(await _api.access());

  @override
  Future<IntegrationAccess> requestAccess() async =>
      appleAccess(await _api.requestAccess());

  @override
  Future<void> openSystemSettings() => _api.openSystemSettings();

  @override
  Future<List<TaskList>> lists() async => [
    for (final l in await _api.lists())
      TaskList(
        id: l.id,
        title: l.title,
        account: l.account,
        writable: l.writable,
      ),
  ];

  @override
  Future<List<TaskItem>> tasks({required bool includeCompleted}) async => [
    for (final task in await _api.tasks(includeCompleted)) _task(task),
  ];

  @override
  Future<TaskItem> task(String id) async => _task(await _api.task(id));

  @override
  Future<TaskItem> create(TaskFields fields) async =>
      _task(await _api.create(_fields(fields)));

  @override
  Future<TaskItem> update(String id, TaskFields fields) async =>
      _task(await _api.update(id, _fields(fields)));

  @override
  Future<void> delete(String id) => _api.delete(id);

  static TaskItem _task(AppleTask t) => TaskItem(
    id: t.id,
    listId: t.listId,
    title: t.title,
    notes: t.notes,
    due: t.dueMs == null
        ? null
        : TaskDue(
            DateTime.fromMillisecondsSinceEpoch(t.dueMs!),
            hasTime: t.dueHasTime,
          ),
    completed: t.completed,
    priority: switch (t.priority) {
      0 => TaskPriority.none,
      < 5 => TaskPriority.high,
      5 => TaskPriority.medium,
      _ => TaskPriority.low,
    },
  );

  static AppleTaskFields _fields(TaskFields f) => AppleTaskFields(
    listId: f.listId,
    title: f.title,
    notes: f.notes,
    dueMs: f.due?.at.millisecondsSinceEpoch,
    dueHasTime: f.due?.hasTime,
    clearDue: f.clearDue,
    completed: f.completed,
    priority: switch (f.priority) {
      null => null,
      TaskPriority.none => 0,
      TaskPriority.high => 1,
      TaskPriority.medium => 5,
      TaskPriority.low => 9,
    },
  );
}

IntegrationAccess appleAccess(AppleCalendarAccess access) => switch (access) {
  AppleCalendarAccess.granted => IntegrationAccess.granted,
  AppleCalendarAccess.notAsked => IntegrationAccess.notAsked,
  AppleCalendarAccess.denied => IntegrationAccess.denied,
  AppleCalendarAccess.restricted => IntegrationAccess.restricted,
};
